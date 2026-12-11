-- ============================================================================
-- EduSHAMIIT Consolidated Baseline Migration
-- ============================================================================
SET statement_timeout = 0;
SET lock_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET search_path TO public, auth, extensions, storage;

-- Views (8), Triggers (185), Storage Buckets & Realtime Publication

BEGIN;

CREATE VIEW public.api_daily_stats AS
 SELECT ((api_request_logs.created_at AT TIME ZONE 'UTC'::text))::date AS log_date,
    (count(*))::integer AS total_requests,
    (count(
        CASE
            WHEN (api_request_logs.status_code < 400) THEN 1
            ELSE NULL::integer
        END))::integer AS success_requests,
    (count(
        CASE
            WHEN (api_request_logs.status_code >= 400) THEN 1
            ELSE NULL::integer
        END))::integer AS failed_requests
   FROM public.api_request_logs
  GROUP BY (((api_request_logs.created_at AT TIME ZONE 'UTC'::text))::date);

CREATE VIEW public.api_path_stats AS
 SELECT api_request_logs.path,
    (count(*))::integer AS total_requests,
    (count(
        CASE
            WHEN (api_request_logs.status_code < 400) THEN 1
            ELSE NULL::integer
        END))::integer AS success_requests,
    avg(api_request_logs.response_time_ms) AS avg_response_time,
    (count(
        CASE
            WHEN (api_request_logs.status_code = 429) THEN 1
            ELSE NULL::integer
        END))::integer AS rate_limit_hits
   FROM public.api_request_logs
  GROUP BY api_request_logs.path;

CREATE VIEW public.dashboard_stats AS
 SELECT p.institute_id,
    count(*) AS total_students,
    avg(
        CASE
            WHEN (a.status = 'present'::text) THEN 100
            ELSE 0
        END) AS avg_attendance,
    avg(((r.marks_obtained / r.total_marks) * (100)::numeric)) AS avg_score
   FROM ((public.profiles p
     LEFT JOIN public.attendance a ON ((p.id = a.student_id)))
     LEFT JOIN public.results r ON ((p.id = r.student_id)))
  WHERE (p.role = 'student'::text)
  GROUP BY p.institute_id;

CREATE VIEW public.live_class_breakout_members AS
 SELECT live_class_breakout_participants.id,
    live_class_breakout_participants.breakout_room_id,
    live_class_breakout_participants.user_id,
    live_class_breakout_participants.assigned_at,
    live_class_breakout_participants.status
   FROM public.live_class_breakout_participants;

CREATE VIEW public.student_profile_stats AS
 WITH exam_stats AS (
         SELECT p_1.id AS student_id,
            (COALESCE(( SELECT sum(es.score) AS sum
                   FROM (public.exam_submissions es
                     JOIN public.exams e ON ((es.exam_id = e.id)))
                  WHERE ((es.student_id = p_1.id) AND (e.results_published_at IS NOT NULL) AND (e.institute_id = p_1.institute_id))), (0)::numeric) + COALESCE(( SELECT sum(r.marks_obtained) AS sum
                   FROM public.results r
                  WHERE ((r.student_id = p_1.id) AND (r.institute_id = p_1.institute_id))), (0)::numeric)) AS exam_obtained,
            ((COALESCE(( SELECT sum(e.total_marks) AS sum
                   FROM (public.exam_submissions es
                     JOIN public.exams e ON ((es.exam_id = e.id)))
                  WHERE ((es.student_id = p_1.id) AND (e.results_published_at IS NOT NULL) AND (e.institute_id = p_1.institute_id))), (0)::bigint))::numeric + COALESCE(( SELECT sum(r.total_marks) AS sum
                   FROM public.results r
                  WHERE ((r.student_id = p_1.id) AND (r.institute_id = p_1.institute_id))), (0)::numeric)) AS exam_max
           FROM public.profiles p_1
          WHERE (p_1.role = 'student'::text)
        ), hw_stats AS (
         SELECT p_1.id AS student_id,
            COALESCE(( SELECT sum(hs.marks) AS sum
                   FROM (public.homework_submissions hs
                     JOIN public.homework h ON ((hs.homework_id = h.id)))
                  WHERE ((hs.student_id = p_1.id) AND (h.institute_id = p_1.institute_id) AND (h.class = p_1.class) AND (h.status = 'active'::text) AND (hs.status = 'graded'::text) AND (hs.marks IS NOT NULL))), (0)::numeric) AS hw_obtained,
            COALESCE(( SELECT sum(h.max_marks) AS sum
                   FROM (public.homework_submissions hs
                     JOIN public.homework h ON ((hs.homework_id = h.id)))
                  WHERE ((hs.student_id = p_1.id) AND (h.institute_id = p_1.institute_id) AND (h.class = p_1.class) AND (h.status = 'active'::text) AND (hs.status = 'graded'::text) AND (hs.marks IS NOT NULL))), (0)::bigint) AS hw_max
           FROM public.profiles p_1
          WHERE (p_1.role = 'student'::text)
        ), weighted_score AS (
         SELECT e.student_id,
                CASE
                    WHEN ((e.exam_max > (0)::numeric) AND (h.hw_max > 0)) THEN round(((((e.exam_obtained / e.exam_max) * (100)::numeric) * 0.6) + (((h.hw_obtained / (h.hw_max)::numeric) * (100)::numeric) * 0.4)), 1)
                    WHEN (e.exam_max > (0)::numeric) THEN round(((e.exam_obtained / e.exam_max) * (100)::numeric), 1)
                    WHEN (h.hw_max > 0) THEN round(((h.hw_obtained / (h.hw_max)::numeric) * (100)::numeric), 1)
                    ELSE 0.0
                END AS avg_score
           FROM (exam_stats e
             JOIN hw_stats h ON ((e.student_id = h.student_id)))
        )
 SELECT p.id AS student_id,
    p.institute_id,
    p.full_name,
    p.class,
    p.session,
    p.avatar_url,
    COALESCE(ws.avg_score, 0.0) AS avg_score,
    COALESCE(round((((( SELECT count(*) AS count
           FROM public.attendance a
          WHERE ((a.student_id = p.id) AND (a.institute_id = p.institute_id) AND (a.status = ANY (ARRAY['present'::text, 'late'::text])))))::numeric / (NULLIF(( SELECT count(*) AS count
           FROM public.attendance a
          WHERE ((a.student_id = p.id) AND (a.institute_id = p.institute_id) AND (a.status = ANY (ARRAY['present'::text, 'absent'::text, 'late'::text])))), 0))::numeric) * (100)::numeric), 1), (0)::numeric) AS attendance_pct,
    COALESCE(( SELECT count(*) AS count
           FROM public.student_achievements sa
          WHERE ((sa.student_id = p.id) AND (sa.institute_id = p.institute_id))), (0)::bigint) AS badges_count,
    COALESCE(( SELECT (count(*) + 1)
           FROM public.profiles p2
          WHERE ((p2.institute_id = p.institute_id) AND (p2.class = p.class) AND (p2.role = 'student'::text) AND (p2.xp_points > p.xp_points))), (1)::bigint) AS class_rank
   FROM (public.profiles p
     LEFT JOIN weighted_score ws ON ((ws.student_id = p.id)))
  WHERE (p.role = 'student'::text);

CREATE VIEW public.student_summary AS
 SELECT p.id,
    p.institute_id,
    p.full_name,
    p.class,
    p.roll_number,
    p.xp_points,
    p.learning_streak,
    count(DISTINCT a.id) AS total_attendance_records,
    count(DISTINCT
        CASE
            WHEN (a.status = 'present'::text) THEN a.id
            ELSE NULL::uuid
        END) AS present_days,
    COALESCE(avg(((r.marks_obtained / r.total_marks) * (100)::numeric)), (0)::numeric) AS avg_score
   FROM ((public.profiles p
     LEFT JOIN public.attendance a ON ((p.id = a.student_id)))
     LEFT JOIN public.results r ON ((p.id = r.student_id)))
  WHERE (p.role = 'student'::text)
  GROUP BY p.id, p.institute_id, p.full_name, p.class, p.roll_number, p.xp_points, p.learning_streak;

CREATE VIEW public.view_payment_bridge_matched_summary AS
 SELECT payment_transactions.institute_id,
    payment_transactions.payment_status,
    date(payment_transactions.received_at) AS tx_date,
    count(*) AS tx_count,
    COALESCE(sum(payment_transactions.amount_paise), (0)::numeric) AS total_paise
   FROM public.payment_transactions
  GROUP BY payment_transactions.institute_id, payment_transactions.payment_status, (date(payment_transactions.received_at));

CREATE MATERIALIZED VIEW public.mv_student_performance_summary AS
 SELECT p.id AS student_id,
    p.institute_id,
    p.class,
    COALESCE(round(avg((((r.marks_obtained)::numeric / NULLIF(r.total_marks, (0)::numeric)) * 100.0)), 2), 0.0) AS average_score_pct,
    COALESCE(count(r.id), (0)::bigint) AS total_exams_taken,
    COALESCE(round(avg(
        CASE
            WHEN (lower(a.status) = ANY (ARRAY['present'::text, 'late'::text])) THEN 100.0
            ELSE 0.0
        END), 2), 0.0) AS attendance_pct,
    now() AS last_refreshed_at
   FROM ((public.profiles p
     LEFT JOIN public.results r ON ((r.student_id = p.id)))
     LEFT JOIN public.attendance a ON ((a.student_id = p.id)))
  WHERE (lower(p.role) = 'student'::text)
  GROUP BY p.id, p.institute_id, p.class
  WITH NO DATA;

CREATE UNIQUE INDEX idx_mv_student_perf_pk ON public.mv_student_performance_summary USING btree (student_id);

CREATE TRIGGER exam_session_xp AFTER UPDATE ON public.exam_sessions FOR EACH ROW WHEN (((new.status = 'submitted'::text) AND (old.status = 'in_progress'::text))) EXECUTE FUNCTION public.trigger_exam_xp();

CREATE TRIGGER grading_policies_updated_at BEFORE UPDATE ON public.grading_policies FOR EACH ROW EXECUTE FUNCTION public.trigger_update_timestamp();

CREATE TRIGGER homework_submission_xp AFTER INSERT ON public.homework_submissions FOR EACH ROW EXECUTE FUNCTION public.trigger_homework_xp();

CREATE TRIGGER profiles_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.trigger_update_timestamp();

CREATE TRIGGER realtime_exam_sessions AFTER UPDATE ON public.exam_sessions FOR EACH ROW EXECUTE FUNCTION public.notify_table_change();

CREATE TRIGGER realtime_messages AFTER INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.notify_table_change();

CREATE TRIGGER realtime_notifications AFTER INSERT ON public.notifications FOR EACH ROW EXECUTE FUNCTION public.notify_table_change();

CREATE TRIGGER institute_partition_trigger AFTER INSERT ON public.institutes FOR EACH ROW EXECUTE FUNCTION public.trigger_create_partitions();

CREATE TRIGGER set_app_roles_updated_at BEFORE UPDATE ON public.app_roles FOR EACH ROW EXECUTE FUNCTION public.handle_app_roles_updated_at();

CREATE TRIGGER set_leave_request_code_trg BEFORE INSERT ON public.leave_applications FOR EACH ROW EXECUTE FUNCTION public.trg_set_leave_request_code();

CREATE TRIGGER tr_set_exam_session_institute_id BEFORE INSERT OR UPDATE ON public.exam_sessions FOR EACH ROW EXECUTE FUNCTION public.set_exam_session_institute_id();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.attendance FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.exam_submissions FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.exams FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.fees FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.homework FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.homework_submissions FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.leave_applications FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.results FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.transport_routes FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.vehicle_trips FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_audit_capture AFTER INSERT OR DELETE OR UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.proc_capture_table_audit_event();

CREATE TRIGGER trg_auto_institute_id_emergency_alerts BEFORE INSERT OR UPDATE ON public.emergency_alerts FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_emergency_contacts BEFORE INSERT OR UPDATE ON public.emergency_contacts FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_exam_submissions BEFORE INSERT OR UPDATE ON public.exam_submissions FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_group_members BEFORE INSERT OR UPDATE ON public.group_members FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_iot_control_log BEFORE INSERT OR UPDATE ON public.iot_control_log FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_live_class_participants BEFORE INSERT OR UPDATE ON public.live_class_participants FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_notifications BEFORE INSERT OR UPDATE ON public.notifications FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_sprint_retro_comments BEFORE INSERT OR UPDATE ON public.sprint_retrospective_comments FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_institute_id_vehicle_insurance_fitness BEFORE INSERT OR UPDATE ON public.vehicle_insurance_fitness FOR EACH ROW EXECUTE FUNCTION public.fn_trg_auto_fill_child_institute_id();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.achievements FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.ai_chat_history FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.ai_insights FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.ai_predictions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.ai_recommendations FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.api_gateway_configs FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.api_request_logs FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.app_roles FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.attendance FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.audit_logs FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.blocked_users FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.call_sessions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.candidate_reentry_requests FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.contact_queries FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.content_distributions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.course_chapters FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.course_topics FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.courses FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.documents FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.driver_documents FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.driver_performance FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.driver_training FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.driver_violations FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.drivers FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.emergency_alerts FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.emergency_contacts FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.event_registrations FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.events FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.exam_incidents FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.exam_monitoring_sessions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.exam_questions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.exam_sessions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.exam_submissions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.exams FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.fees FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.gps_devices FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.grading_policies FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.group_members FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.groups FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.homework FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.homework_submissions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.infra_alerts FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.infra_institute_metrics FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.infra_servers FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.infra_services FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.iot_control_log FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.iot_device_states FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.iot_devices FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.iot_scheduled_actions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.it_support_ticket_attachments FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.it_support_ticket_messages FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.it_support_tickets FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.knowledge_base FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.leave_applications FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.library_books FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.library_borrows FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.library_requests FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_attendance FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_chapters FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_chats FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_comments FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_likes FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_notes FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_participants FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_ratings FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_recordings FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_class_resources FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.live_classes FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.messages FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.module_categories FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.module_requests FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.modules FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.notice_registrations FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.notices FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.notifications FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.password_resets FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.question_bank FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.results FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.salary FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.salary_advances FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.institute_mail_subscriptions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.institute_payment_configs FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.institutes FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.student_achievements FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.student_topic_progress FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.student_transport FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.student_trip_logs FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.study_materials FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.subjects FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.subscription_plans FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.system_configurations FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.timetable FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.transport_route_stops FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.transport_routes FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.trip_stop_logs FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.user_active_sessions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.user_documents FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.user_settings FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vault_secret_metadata FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vault_secret_versions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicle_categories FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicle_documents FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicle_insurance_fitness FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicle_live_alerts FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicle_maintenance FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicle_trips FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at BEFORE UPDATE ON public.xp_transactions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_auto_updated_at_institute_domains BEFORE UPDATE ON public.institute_domains FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_exams_sync_ra AFTER INSERT OR DELETE OR UPDATE ON public.exams FOR EACH ROW EXECUTE FUNCTION public.fn_trg_exams_sync_ra();

CREATE TRIGGER trg_fees_updated_at BEFORE UPDATE ON public.fees FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_hostel_sync_admission_to_fee_account AFTER INSERT OR UPDATE ON public.hostel_admissions FOR EACH ROW EXECUTE FUNCTION public.fn_hostel_sync_admission_to_fee_account();

CREATE TRIGGER trg_hostel_sync_admission_to_fee_heads AFTER INSERT OR UPDATE ON public.hostel_admissions FOR EACH ROW EXECUTE FUNCTION public.fn_hostel_sync_admission_to_fee_heads();

CREATE TRIGGER trg_hostel_sync_bed_and_room_occupancy BEFORE INSERT OR DELETE OR UPDATE ON public.hostel_allocations FOR EACH ROW EXECUTE FUNCTION public.fn_hostel_sync_bed_and_room_occupancy();

CREATE TRIGGER trg_immutable_platform_audit_logs BEFORE DELETE OR UPDATE ON public.platform_audit_logs FOR EACH ROW EXECUTE FUNCTION public.fn_block_platform_audit_mutation();

CREATE TRIGGER trg_leave_applications_balance_sync AFTER INSERT OR DELETE OR UPDATE ON public.leave_applications FOR EACH ROW EXECUTE FUNCTION public.trg_sync_leave_balances_on_application_change();

CREATE TRIGGER trg_lms_content_issue_reports_updated_at BEFORE UPDATE ON public.lms_content_issue_reports FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_lms_course_enrollments_updated_at BEFORE UPDATE ON public.lms_course_enrollments FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_lms_course_resources_updated_at BEFORE UPDATE ON public.lms_course_resources FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_lms_discussions_updated_at BEFORE UPDATE ON public.lms_discussions FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_lms_student_preferences_updated_at BEFORE UPDATE ON public.lms_student_preferences FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_lms_studio_settings_updated_at BEFORE UPDATE ON public.lms_studio_settings FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_lms_teacher_assignments_updated_at BEFORE UPDATE ON public.lms_teacher_assignments FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_payments_updated_at BEFORE UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_profiles_sync_role_id BEFORE INSERT OR UPDATE OF role, role_id, institute_id ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.fn_profiles_sync_role_id();

CREATE TRIGGER trg_protect_last_platform_owner_role BEFORE DELETE OR UPDATE ON public.platform_user_roles FOR EACH ROW EXECUTE FUNCTION public.fn_protect_last_platform_owner();

CREATE TRIGGER trg_protect_last_platform_owner_user BEFORE DELETE OR UPDATE ON public.platform_users FOR EACH ROW EXECUTE FUNCTION public.fn_protect_last_platform_owner();

CREATE TRIGGER trg_st_alert_prefs_updated_at BEFORE UPDATE ON public.student_transport_alert_preferences FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_st_avail_updated_at BEFORE UPDATE ON public.student_transport_availability FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_st_change_req_updated_at BEFORE UPDATE ON public.student_transport_change_requests FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

CREATE TRIGGER trg_sync_assignments_to_room AFTER INSERT OR UPDATE OF status, deleted_at ON public.room_assignments FOR EACH ROW EXECUTE FUNCTION public.fn_sync_assignments_to_room();

CREATE TRIGGER trg_sync_calendar_deletion_to_schedules AFTER UPDATE OF deleted_at ON public.calendars FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_calendar_deletion_to_schedules();

CREATE TRIGGER trg_sync_calendar_hard_deletion AFTER DELETE ON public.calendars FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_calendar_hard_deletion();

CREATE TRIGGER trg_sync_enterprise_data_ops_metrics AFTER INSERT OR UPDATE ON public.enterprise_data_operations FOR EACH ROW EXECUTE FUNCTION public.fn_sync_enterprise_data_operations_metrics();

CREATE TRIGGER trg_sync_group_members_user_id BEFORE INSERT OR UPDATE ON public.group_members FOR EACH ROW EXECUTE FUNCTION public.trg_sync_group_members_user_id();

CREATE TRIGGER trg_sync_inventory_items_to_lookups AFTER INSERT OR UPDATE OF item_name, sku, is_active, description ON public.inventory_items FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_inventory_items_to_lookups();

CREATE TRIGGER trg_sync_inventory_stores_to_lookups AFTER INSERT OR UPDATE OF store_name, store_code, location, is_active ON public.inventory_stores FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_inventory_stores_to_lookups();

CREATE TRIGGER trg_sync_inventory_suppliers_to_lookups AFTER INSERT OR UPDATE OF supplier_name, supplier_code, company_name, is_active ON public.inventory_suppliers FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_inventory_suppliers_to_lookups();

CREATE TRIGGER trg_sync_library_book_copy_counts AFTER INSERT OR DELETE OR UPDATE ON public.library_book_copies FOR EACH ROW EXECUTE FUNCTION public.fn_sync_library_book_copy_counts();

CREATE TRIGGER trg_sync_lookup_values_to_inventory AFTER INSERT OR UPDATE ON public.lookup_values FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_lookup_values_to_inventory();

CREATE TRIGGER trg_sync_profile_to_driver AFTER INSERT OR DELETE OR UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.sync_profile_to_driver();

CREATE TRIGGER trg_sync_recurrence_vehicle_trips AFTER INSERT OR DELETE OR UPDATE ON public.schedule_recurrence FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_recurrence_vehicle_trips();

CREATE TRIGGER trg_sync_rooms_occupancy_assignments AFTER INSERT OR UPDATE OF assignment_status, current_occupancy, deleted_at, name, room_type, responsible_person_name ON public.rooms FOR EACH ROW EXECUTE FUNCTION public.fn_sync_rooms_occupancy_assignments();

CREATE TRIGGER trg_sync_schedule_cancellation_to_trips AFTER UPDATE OF deleted_at, status ON public.schedules FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_schedule_cancellation_to_trips();

CREATE TRIGGER trg_sync_schedule_deletion_to_trips AFTER DELETE ON public.schedules FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_schedule_deletion_to_trips();

CREATE TRIGGER trg_sync_schedule_vehicle_trips AFTER INSERT OR UPDATE OF route_id, start_time, end_time, is_recurring, status, deleted_at ON public.schedules FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_schedule_vehicle_trips();

CREATE TRIGGER trg_sync_work_board_lookup AFTER INSERT OR DELETE OR UPDATE ON public.lookup_values FOR EACH ROW EXECUTE FUNCTION public.fn_trg_sync_work_board_lookup();

CREATE TRIGGER trg_work_items_sync_ra AFTER INSERT OR DELETE OR UPDATE ON public.work_items FOR EACH ROW EXECUTE FUNCTION public.trg_fn_work_items_sync_ra();

CREATE TRIGGER trigger_message_notification AFTER INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.trigger_message_notification_func();

CREATE TRIGGER user_settings_updated_at BEFORE UPDATE ON public.user_settings FOR EACH ROW EXECUTE FUNCTION public.trigger_update_timestamp();

-- Storage Buckets (safe whether run before or after Supabase Storage service init)
DO $$
BEGIN
    IF to_regclass('storage.buckets') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='public') THEN
            INSERT INTO storage.buckets (id, name, public, file_size_limit)
            VALUES
                ('avatars', 'avatars', true, 10485760),
                ('documents', 'documents', true, 104857600),
                ('ai-chat-attachments', 'ai-chat-attachments', true, 52428800),
                ('live-class-recordings', 'live-class-recordings', true, 5368709120),
                ('live-classes', 'live-classes', true, 5368709120)
            ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public;
        ELSE
            INSERT INTO storage.buckets (id, name)
            VALUES
                ('avatars', 'avatars'),
                ('documents', 'documents'),
                ('ai-chat-attachments', 'ai-chat-attachments'),
                ('live-class-recordings', 'live-class-recordings'),
                ('live-classes', 'live-classes')
            ON CONFLICT (id) DO NOTHING;
        END IF;
    END IF;
END $$;

-- Realtime Publication
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'live_class_comments') THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.live_class_comments;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'messages') THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
        END IF;
    END IF;
END $$;
COMMIT;
