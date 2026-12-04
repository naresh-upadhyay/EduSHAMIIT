-- ============================================================================
-- Migration 649: Student Attendance Portal & Bi-Directional Admin Sync
-- ============================================================================
-- 1. Table: public.attendance_correction_requests
--    Allows students to submit regularization/correction requests directly from
--    their Attendance screen, which appear inside Admin Attendance Management and
--    auto-update attendance_daily_records / attendance_period_records on approval.
-- 2. Functions:
--    - public.fn_get_student_attendance_portal(...)
--    - public.fn_submit_attendance_correction_request(...)
--    - public.fn_get_attendance_correction_requests(...)
--    - public.fn_process_attendance_correction_request(...)
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.attendance_correction_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    request_code VARCHAR(40) NOT NULL DEFAULT '',
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    class_id UUID REFERENCES public.academic_classes(id) ON DELETE SET NULL,
    section_id UUID REFERENCES public.academic_sections(id) ON DELETE SET NULL,
    attendance_date DATE NOT NULL,
    scope VARCHAR(20) NOT NULL DEFAULT 'DAILY', -- 'DAILY' or 'PERIOD'
    period_number INT,
    subject_id UUID,
    subject_name VARCHAR(200),
    current_status VARCHAR(30) DEFAULT 'NOT_MARKED',
    requested_status VARCHAR(30) NOT NULL DEFAULT 'PRESENT',
    reason TEXT NOT NULL,
    evidence_url TEXT,
    status VARCHAR(20) NOT NULL DEFAULT 'PENDING', -- 'PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'
    admin_remarks TEXT,
    reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_att_corr_student_date
    ON public.attendance_correction_requests(school_id, student_id, attendance_date DESC);

CREATE INDEX IF NOT EXISTS idx_att_corr_admin_status
    ON public.attendance_correction_requests(school_id, status, created_at DESC);


-- ============================================================================
-- Helper: Normalize Attendance Status Tokens Consistently
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_norm_att_status(p_raw TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_s TEXT;
BEGIN
    v_s := UPPER(TRIM(COALESCE(p_raw, '')));
    v_s := REPLACE(REPLACE(v_s, ' ', '_'), '-', '_');
    IF v_s IN ('', 'NOT_MARKED', 'UNMARKED', 'NONE', 'NULL') THEN
        RETURN 'NOT_MARKED';
    ELSIF v_s IN ('PRESENT', 'P') THEN
        RETURN 'PRESENT';
    ELSIF v_s IN ('ABSENT', 'A') THEN
        RETURN 'ABSENT';
    ELSIF v_s IN ('LATE', 'L', 'TARDY') THEN
        RETURN 'LATE';
    ELSIF v_s IN ('HALF_DAY', 'HALFDAY', 'HD') THEN
        RETURN 'HALF_DAY';
    ELSIF v_s IN ('ON_LEAVE', 'LEAVE', 'EXCUSED', 'OFFICIAL_LEAVE') THEN
        RETURN 'ON_LEAVE';
    ELSIF v_s IN ('VOID', 'CANCELLED', 'HOLIDAY') THEN
        RETURN 'VOID';
    END IF;
    RETURN v_s;
END;
$$;


-- ============================================================================
-- 1. Student Attendance Portal Unified Read Stored Procedure
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_student_attendance_portal(
    p_school_id UUID,
    p_student_id UUID,
    p_start_date DATE DEFAULT NULL,
    p_end_date DATE DEFAULT NULL,
    p_month INT DEFAULT NULL,
    p_year INT DEFAULT NULL,
    p_status_filter TEXT DEFAULT 'ALL',
    p_subject_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_profile RECORD;
    v_settings JSONB;
    v_cal_year INT;
    v_cal_month INT;
    v_cal_start DATE;
    v_cal_end DATE;
    v_filter_status TEXT;
    v_search TEXT;
    v_page INT;
    v_size INT;
    v_offset INT;

    -- Metrics
    v_present_days INT := 0;
    v_absent_days INT := 0;
    v_late_days INT := 0;
    v_half_days INT := 0;
    v_leave_days INT := 0;
    v_void_days INT := 0;
    v_total_days INT := 0;
    v_valid_days INT := 0;
    v_effective_present NUMERIC := 0.0;
    v_overall_pct NUMERIC := 0.0;
    v_min_required NUMERIC := 75.0;
    v_classes_needed INT := 0;
    v_safe_buffer INT := 0;
    v_standing TEXT := 'No Data';
    v_current_streak INT := 0;
    v_best_streak INT := 0;

    -- Collections
    v_subject_wise JSONB := '[]'::JSONB;
    v_monthly JSONB := '[]'::JSONB;
    v_day_of_week JSONB := '[]'::JSONB;
    v_calendar_days JSONB := '[]'::JSONB;
    v_records JSONB := '[]'::JSONB;
    v_legacy_records JSONB := '[]'::JSONB;
    v_corrections JSONB := '[]'::JSONB;
    v_recent_leaves JSONB := '[]'::JSONB;
    v_today_summary JSONB := '{}'::JSONB;
    v_available_subjects JSONB := '[]'::JSONB;
    v_total_filtered INT := 0;
    v_total_pages INT := 1;
    v_corr_pending INT := 0;
BEGIN
    v_page := GREATEST(COALESCE(p_page, 1), 1);
    v_size := GREATEST(LEAST(COALESCE(p_page_size, 20), 100), 5);
    v_offset := (v_page - 1) * v_size;
    v_filter_status := UPPER(TRIM(COALESCE(NULLIF(p_status_filter, ''), 'ALL')));
    IF v_filter_status = 'ALL STATUS' THEN
        v_filter_status := 'ALL';
    END IF;
    v_search := LOWER(TRIM(COALESCE(p_search, '')));

    v_cal_year := COALESCE(p_year, EXTRACT(YEAR FROM CURRENT_DATE)::INT);
    v_cal_month := COALESCE(p_month, EXTRACT(MONTH FROM CURRENT_DATE)::INT);
    IF v_cal_month < 1 OR v_cal_month > 12 THEN
        v_cal_month := EXTRACT(MONTH FROM CURRENT_DATE)::INT;
    END IF;
    v_cal_start := MAKE_DATE(v_cal_year, v_cal_month, 1);
    v_cal_end := (v_cal_start + INTERVAL '1 month' - INTERVAL '1 day')::DATE;

    -- 1. Student Profile & Active Class Assignment
    SELECT
        p.id,
        COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Student') AS full_name,
        p.email,
        p.avatar_url,
        p.admission_number,
        COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
        sca.class_id,
        COALESCE(asec.name, '') AS section_name,
        sca.section_id,
        COALESCE(sca.roll_number::TEXT, p.roll_number::TEXT, '') AS roll_number
    INTO v_profile
    FROM public.profiles p
    LEFT JOIN public.student_class_assignments sca
        ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
    WHERE p.id = p_student_id AND p.school_id = p_school_id
    LIMIT 1;

    IF v_profile.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Student profile not found');
    END IF;

    -- 2. Institutional Attendance Settings
    SELECT jsonb_build_object(
        'allow_late', COALESCE(s.allow_late, TRUE),
        'late_cutoff_minutes', COALESCE(s.late_cutoff_minutes, 15),
        'auto_mark_approved_leave', COALESCE(s.auto_mark_approved_leave, TRUE),
        'lock_after_hours', COALESCE(s.lock_after_hours, 24),
        'min_attendance_threshold', 75.0
    )
    INTO v_settings
    FROM public.attendance_settings s
    WHERE s.school_id = p_school_id
    LIMIT 1;

    IF v_settings IS NULL THEN
        v_settings := jsonb_build_object(
            'allow_late', TRUE,
            'late_cutoff_minutes', 15,
            'auto_mark_approved_leave', TRUE,
            'lock_after_hours', 24,
            'min_attendance_threshold', 75.0
        );
    END IF;

    -- 3. Materialize unified Daily & Period datasets into TEMP tables inside transaction/call
    CREATE TEMP TABLE IF NOT EXISTS _tmp_stu_daily (
        rec_id UUID,
        att_date DATE,
        status TEXT,
        remarks TEXT,
        is_locked BOOLEAN,
        is_overridden BOOLEAN,
        override_reason TEXT,
        marked_by_name TEXT,
        source TEXT,
        updated_at TIMESTAMPTZ
    ) ON COMMIT DROP;
    TRUNCATE _tmp_stu_daily;

    CREATE TEMP TABLE IF NOT EXISTS _tmp_stu_periods (
        rec_id UUID,
        att_date DATE,
        period_number INT,
        subject_id UUID,
        subject_name TEXT,
        subject_code TEXT,
        subject_color TEXT,
        status TEXT,
        remarks TEXT,
        is_locked BOOLEAN,
        is_overridden BOOLEAN,
        override_reason TEXT,
        marked_by_name TEXT,
        source TEXT,
        updated_at TIMESTAMPTZ
    ) ON COMMIT DROP;
    TRUNCATE _tmp_stu_periods;

    -- Populate Daily Records (Authoritative Admin Daily Attendance + Legacy fallback + Approved Leaves)
    INSERT INTO _tmp_stu_daily
    SELECT
        adr.id,
        adr.attendance_date,
        public.fn_norm_att_status(adr.status),
        COALESCE(adr.remarks, ''),
        COALESCE(adr.is_locked, FALSE),
        COALESCE(adr.is_overridden, FALSE),
        COALESCE(adr.override_reason, ''),
        COALESCE(pm.full_name, 'Admin / Teacher'),
        'DAILY_RECORD',
        COALESCE(adr.updated_at, adr.created_at)
    FROM public.attendance_daily_records adr
    LEFT JOIN public.profiles pm ON pm.id = COALESCE(adr.updated_by, adr.created_by, adr.locked_by)
    WHERE adr.school_id = p_school_id
      AND adr.student_id = p_student_id
      AND public.fn_norm_att_status(adr.status) <> 'NOT_MARKED';

    -- Legacy full-day records (only dates not already in attendance_daily_records)
    INSERT INTO _tmp_stu_daily
    SELECT
        a.id,
        a.date,
        public.fn_norm_att_status(a.status),
        COALESCE(a.remarks, ''),
        FALSE,
        FALSE,
        '',
        COALESCE(pm.full_name, 'Teacher'),
        'LEGACY_DAILY',
        COALESCE(a.updated_at, a.created_at)
    FROM public.attendance a
    LEFT JOIN public.profiles pm ON pm.id = COALESCE(a.corrected_by, a.marked_by, a.teacher_id)
    WHERE a.school_id = p_school_id
      AND a.student_id = p_student_id
      AND a.subject_id IS NULL
      AND public.fn_norm_att_status(a.status) <> 'NOT_MARKED'
      AND NOT EXISTS (
          SELECT 1 FROM _tmp_stu_daily d WHERE d.att_date = a.date
      );

    -- Populate Period / Subject Records (attendance_period_records + legacy subject attendance)
    INSERT INTO _tmp_stu_periods
    SELECT
        apr.id,
        apr.attendance_date,
        COALESCE(apr.period_number, 1),
        apr.subject_id,
        COALESCE(asub.name, lsub.name, 'General Period'),
        COALESCE(asub.code, ''),
        COALESCE(asub.color, lsub.color, '#4F46E5'),
        public.fn_norm_att_status(apr.status),
        COALESCE(apr.remarks, ''),
        COALESCE(apr.is_locked, FALSE) OR COALESCE(apr.locked_by_all_day, FALSE),
        COALESCE(apr.is_overridden, FALSE),
        COALESCE(apr.override_reason, ''),
        COALESCE(pm.full_name, 'Teacher'),
        'PERIOD_RECORD',
        COALESCE(apr.updated_at, apr.created_at)
    FROM public.attendance_period_records apr
    LEFT JOIN public.academic_subjects asub ON asub.id = apr.subject_id
    LEFT JOIN public.subjects lsub ON lsub.id = apr.subject_id
    LEFT JOIN public.profiles pm ON pm.id = COALESCE(apr.overridden_by, apr.updated_by, apr.created_by)
    WHERE apr.school_id = p_school_id
      AND apr.student_id = p_student_id
      AND public.fn_norm_att_status(apr.status) <> 'NOT_MARKED';

    INSERT INTO _tmp_stu_periods
    SELECT
        a.id,
        a.date,
        1,
        a.subject_id,
        COALESCE(asub.name, lsub.name, 'Subject Class'),
        COALESCE(asub.code, ''),
        COALESCE(asub.color, lsub.color, '#4F46E5'),
        public.fn_norm_att_status(a.status),
        COALESCE(a.remarks, ''),
        FALSE,
        FALSE,
        '',
        COALESCE(pm.full_name, 'Teacher'),
        'LEGACY_SUBJECT',
        COALESCE(a.updated_at, a.created_at)
    FROM public.attendance a
    LEFT JOIN public.academic_subjects asub ON asub.id = a.subject_id
    LEFT JOIN public.subjects lsub ON lsub.id = a.subject_id
    LEFT JOIN public.profiles pm ON pm.id = COALESCE(a.corrected_by, a.marked_by, a.teacher_id)
    WHERE a.school_id = p_school_id
      AND a.student_id = p_student_id
      AND a.subject_id IS NOT NULL
      AND public.fn_norm_att_status(a.status) <> 'NOT_MARKED'
      AND NOT EXISTS (
          SELECT 1 FROM _tmp_stu_periods p
          WHERE p.att_date = a.date AND p.subject_id = a.subject_id
      );

    -- If period records exist for a day that lacks a master daily record, synthesize daily view
    INSERT INTO _tmp_stu_daily
    SELECT
        gen_random_uuid(),
        p.att_date,
        CASE
            WHEN COUNT(*) FILTER (WHERE p.status = 'ON_LEAVE') > 0
                 AND COUNT(*) FILTER (WHERE p.status = 'PRESENT') = 0 THEN 'ON_LEAVE'
            WHEN COUNT(*) FILTER (WHERE p.status = 'PRESENT') = COUNT(*) THEN 'PRESENT'
            WHEN COUNT(*) FILTER (WHERE p.status IN ('PRESENT', 'LATE')) = COUNT(*) THEN 'LATE'
            WHEN ROUND(
                (COUNT(*) FILTER (WHERE p.status IN ('PRESENT', 'LATE'))::NUMERIC
                 / NULLIF(COUNT(*) FILTER (WHERE p.status <> 'VOID'), 0)::NUMERIC) * 100.0, 1
            ) >= 75.0 THEN 'PRESENT'
            WHEN ROUND(
                (COUNT(*) FILTER (WHERE p.status IN ('PRESENT', 'LATE'))::NUMERIC
                 / NULLIF(COUNT(*) FILTER (WHERE p.status <> 'VOID'), 0)::NUMERIC) * 100.0, 1
            ) >= 50.0 THEN 'HALF_DAY'
            ELSE 'ABSENT'
        END,
        'Derived from period-wise attendance',
        FALSE,
        FALSE,
        '',
        MAX(p.marked_by_name),
        'PERIOD_DERIVED',
        MAX(p.updated_at)
    FROM _tmp_stu_periods p
    WHERE NOT EXISTS (
        SELECT 1 FROM _tmp_stu_daily d WHERE d.att_date = p.att_date
    )
    GROUP BY p.att_date;

    -- Overlay approved leave dates that are not explicitly recorded in daily_records
    INSERT INTO _tmp_stu_daily
    SELECT DISTINCT ON (gs::DATE)
        la.id,
        gs::DATE,
        'ON_LEAVE',
        'Approved Leave: ' || COALESCE(NULLIF(TRIM(la.leave_type), ''), 'Leave') ||
            CASE WHEN COALESCE(la.reason, '') <> '' THEN ' — ' || la.reason ELSE '' END,
        TRUE,
        FALSE,
        '',
        COALESCE(pm.full_name, 'Admin'),
        'APPROVED_LEAVE',
        COALESCE(la.reviewed_at, la.approved_at, la.updated_at, la.created_at)
    FROM public.leave_applications la
    CROSS JOIN LATERAL generate_series(la.start_date, la.end_date, INTERVAL '1 day') gs
    LEFT JOIN public.profiles pm ON pm.id = COALESCE(la.reviewed_by, la.approved_by)
    WHERE la.school_id = p_school_id
      AND la.applicant_id = p_student_id
      AND LOWER(COALESCE(la.status, '')) IN ('approved', 'active')
      AND gs::DATE <= CURRENT_DATE
      AND NOT EXISTS (
          SELECT 1 FROM _tmp_stu_daily d WHERE d.att_date = gs::DATE
      )
    ORDER BY gs::DATE, la.created_at DESC;

    -- 4. Overall KPI Summary (respecting optional p_start_date / p_end_date if provided)
    SELECT
        COUNT(*) FILTER (WHERE (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date)),
        COUNT(*) FILTER (WHERE d.status = 'PRESENT' AND (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date)),
        COUNT(*) FILTER (WHERE d.status = 'ABSENT' AND (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date)),
        COUNT(*) FILTER (WHERE d.status = 'LATE' AND (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date)),
        COUNT(*) FILTER (WHERE d.status = 'HALF_DAY' AND (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date)),
        COUNT(*) FILTER (WHERE d.status = 'ON_LEAVE' AND (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date)),
        COUNT(*) FILTER (WHERE d.status = 'VOID' AND (p_start_date IS NULL OR d.att_date >= p_start_date) AND (p_end_date IS NULL OR d.att_date <= p_end_date))
    INTO
        v_total_days, v_present_days, v_absent_days, v_late_days, v_half_days, v_leave_days, v_void_days
    FROM _tmp_stu_daily d;

    v_valid_days := v_present_days + v_absent_days + v_late_days + v_half_days + v_leave_days;
    v_effective_present := v_present_days + v_late_days + (v_half_days * 0.5);

    IF v_valid_days > 0 THEN
        v_overall_pct := ROUND((v_effective_present / v_valid_days::NUMERIC) * 100.0, 1);
        IF v_overall_pct >= v_min_required THEN
            v_standing := 'Good Standing';
            v_classes_needed := 0;
            v_safe_buffer := GREATEST(FLOOR((v_effective_present / (v_min_required / 100.0)) - v_valid_days)::INT, 0);
        ELSE
            v_standing := CASE WHEN v_overall_pct >= 65.0 THEN 'Borderline' ELSE 'At Risk' END;
            v_classes_needed := GREATEST(CEIL(((v_min_required / 100.0) * v_valid_days - v_effective_present) / (1.0 - (v_min_required / 100.0)))::INT, 0);
            v_safe_buffer := 0;
        END IF;
    ELSE
        v_overall_pct := 0.0;
        v_standing := 'No Data';
    END IF;

    -- Streaks (chronological consecutive PRESENT / LATE days)
    WITH ordered_days AS (
        SELECT
            att_date,
            CASE WHEN status IN ('PRESENT', 'LATE') THEN 1 ELSE 0 END AS is_ok
        FROM _tmp_stu_daily
        WHERE status <> 'VOID'
        ORDER BY att_date ASC
    ),
    grouped AS (
        SELECT
            att_date,
            is_ok,
            SUM(CASE WHEN is_ok = 0 THEN 1 ELSE 0 END) OVER (ORDER BY att_date) AS grp
        FROM ordered_days
    ),
    streak_lens AS (
        SELECT grp, COUNT(*) AS len, MAX(att_date) AS max_dt
        FROM grouped
        WHERE is_ok = 1
        GROUP BY grp
    )
    SELECT
        COALESCE((SELECT len FROM streak_lens ORDER BY max_dt DESC LIMIT 1), 0),
        COALESCE((SELECT MAX(len) FROM streak_lens), 0)
    INTO v_current_streak, v_best_streak;

    -- Check if the latest recorded day was NOT ok -> current streak is 0
    IF EXISTS (
        SELECT 1 FROM _tmp_stu_daily
        WHERE status <> 'VOID'
        ORDER BY att_date DESC
        LIMIT 1
    ) THEN
        IF (SELECT status FROM _tmp_stu_daily WHERE status <> 'VOID' ORDER BY att_date DESC LIMIT 1) NOT IN ('PRESENT', 'LATE') THEN
            v_current_streak := 0;
        END IF;
    END IF;

    -- 5. Subject-Wise Breakdown (Period Records + Daily Aggregate Row if Daily exists)
    WITH sub_agg AS (
        SELECT
            COALESCE(p.subject_id::TEXT, 'ALL_DAY_' || MD5(p.subject_name)) AS key_id,
            p.subject_id,
            p.subject_name,
            MAX(p.subject_code) AS subject_code,
            MAX(p.subject_color) AS subject_color,
            COUNT(*) FILTER (WHERE p.status = 'PRESENT') AS pres_cnt,
            COUNT(*) FILTER (WHERE p.status = 'ABSENT') AS abs_cnt,
            COUNT(*) FILTER (WHERE p.status = 'LATE') AS late_cnt,
            COUNT(*) FILTER (WHERE p.status = 'HALF_DAY') AS half_cnt,
            COUNT(*) FILTER (WHERE p.status = 'ON_LEAVE') AS leave_cnt,
            COUNT(*) FILTER (WHERE p.status <> 'VOID') AS total_cnt,
            MAX(p.marked_by_name) AS teacher_name,
            MAX(p.att_date) AS last_date
        FROM _tmp_stu_periods p
        WHERE (p_start_date IS NULL OR p.att_date >= p_start_date)
          AND (p_end_date IS NULL OR p.att_date <= p_end_date)
        GROUP BY p.subject_id, p.subject_name
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'subject', s.subject_name,
                'subject_id', s.subject_id,
                'subject_code', s.subject_code,
                'subject_color', s.subject_color,
                'teacher_name', s.teacher_name,
                'last_marked_date', s.last_date,
                'present', (s.pres_cnt + s.late_cnt),
                'exact_present', s.pres_cnt,
                'absent', s.abs_cnt,
                'late', s.late_cnt,
                'half_day', s.half_cnt,
                'on_leave', s.leave_cnt,
                'total', s.total_cnt,
                'pct', CASE WHEN s.total_cnt > 0
                            THEN ROUND(((s.pres_cnt + s.late_cnt + (s.half_cnt * 0.5))::NUMERIC / s.total_cnt::NUMERIC) * 100.0, 1)
                            ELSE 0.0 END
            ) ORDER BY
                CASE WHEN s.total_cnt > 0
                     THEN ((s.pres_cnt + s.late_cnt + (s.half_cnt * 0.5))::NUMERIC / s.total_cnt::NUMERIC)
                     ELSE 1 END ASC,
                s.subject_name ASC
        ),
        '[]'::JSONB
    )
    INTO v_subject_wise
    FROM sub_agg s;

    -- Also expose Entire Day summary card in subject_wise ONLY if there are zero period records
    IF jsonb_array_length(v_subject_wise) = 0 AND v_valid_days > 0 THEN
        v_subject_wise := jsonb_build_array(
            jsonb_build_object(
                'subject', 'Full-Day Master Attendance',
                'subject_id', NULL,
                'subject_code', 'DAILY',
                'subject_color', '#4F46E5',
                'teacher_name', 'Class Teacher / Admin',
                'last_marked_date', (SELECT MAX(att_date) FROM _tmp_stu_daily),
                'present', (v_present_days + v_late_days),
                'exact_present', v_present_days,
                'absent', v_absent_days,
                'late', v_late_days,
                'half_day', v_half_days,
                'on_leave', v_leave_days,
                'total', v_valid_days,
                'pct', v_overall_pct
            )
        );
    END IF;

    SELECT COALESCE(
        jsonb_agg(jsonb_build_object('id', s.subject_id, 'name', s.subject_name, 'color', s.subject_color) ORDER BY s.subject_name),
        '[]'::JSONB
    )
    INTO v_available_subjects
    FROM (
        SELECT DISTINCT subject_id, subject_name, subject_color
        FROM _tmp_stu_periods
        WHERE subject_id IS NOT NULL
    ) s;

    -- 6. Monthly Trend (Chronological)
    WITH m_agg AS (
        SELECT
            TO_CHAR(att_date, 'Mon YYYY') AS month_label,
            TO_CHAR(att_date, 'YYYY-MM') AS sort_key,
            COUNT(*) FILTER (WHERE status = 'PRESENT') AS pres_cnt,
            COUNT(*) FILTER (WHERE status = 'ABSENT') AS abs_cnt,
            COUNT(*) FILTER (WHERE status = 'LATE') AS late_cnt,
            COUNT(*) FILTER (WHERE status = 'HALF_DAY') AS half_cnt,
            COUNT(*) FILTER (WHERE status = 'ON_LEAVE') AS leave_cnt,
            COUNT(*) FILTER (WHERE status <> 'VOID') AS tot_cnt
        FROM _tmp_stu_daily
        GROUP BY TO_CHAR(att_date, 'Mon YYYY'), TO_CHAR(att_date, 'YYYY-MM')
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'month', m.month_label,
                'sort_key', m.sort_key,
                'present', (m.pres_cnt + m.late_cnt),
                'exact_present', m.pres_cnt,
                'absent', m.abs_cnt,
                'late', m.late_cnt,
                'half_day', m.half_cnt,
                'on_leave', m.leave_cnt,
                'total', m.tot_cnt,
                'pct', CASE WHEN m.tot_cnt > 0
                            THEN ROUND(((m.pres_cnt + m.late_cnt + (m.half_cnt * 0.5))::NUMERIC / m.tot_cnt::NUMERIC) * 100.0, 1)
                            ELSE 0.0 END
            ) ORDER BY m.sort_key ASC
        ),
        '[]'::JSONB
    )
    INTO v_monthly
    FROM m_agg m;

    -- 7. Day-of-Week Pattern (Mon..Sat)
    WITH dow_agg AS (
        SELECT
            EXTRACT(ISODOW FROM att_date)::INT AS iso_dow,
            TO_CHAR(att_date, 'Dy') AS day_label,
            COUNT(*) FILTER (WHERE status <> 'VOID') AS tot_cnt,
            COUNT(*) FILTER (WHERE status IN ('PRESENT', 'LATE')) AS ok_cnt,
            COUNT(*) FILTER (WHERE status = 'HALF_DAY') AS half_cnt
        FROM _tmp_stu_daily
        GROUP BY EXTRACT(ISODOW FROM att_date)::INT, TO_CHAR(att_date, 'Dy')
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'dow', d.iso_dow,
                'day', d.day_label,
                'total', d.tot_cnt,
                'present', d.ok_cnt,
                'pct', CASE WHEN d.tot_cnt > 0
                            THEN ROUND(((d.ok_cnt + (d.half_cnt * 0.5))::NUMERIC / d.tot_cnt::NUMERIC) * 100.0, 1)
                            ELSE 0.0 END
            ) ORDER BY d.iso_dow ASC
        ),
        '[]'::JSONB
    )
    INTO v_day_of_week
    FROM dow_agg d;

    -- 8. Interactive Calendar Matrix for Requested Month (with Periods & Leave Overlay)
    WITH cal_dates AS (
        SELECT gs::DATE AS dt
        FROM generate_series(v_cal_start, v_cal_end, INTERVAL '1 day') gs
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'date', TO_CHAR(cd.dt, 'YYYY-MM-DD'),
                'day', EXTRACT(DAY FROM cd.dt)::INT,
                'day_name', TO_CHAR(cd.dt, 'Dy'),
                'is_weekend', (EXTRACT(ISODOW FROM cd.dt)::INT = 7),
                'status', COALESCE(d.status, 'NOT_MARKED'),
                'remarks', COALESCE(d.remarks, ''),
                'is_locked', COALESCE(d.is_locked, FALSE),
                'is_overridden', COALESCE(d.is_overridden, FALSE),
                'override_reason', COALESCE(d.override_reason, ''),
                'marked_by_name', COALESCE(d.marked_by_name, ''),
                'source', COALESCE(d.source, ''),
                'periods', COALESCE((
                    SELECT jsonb_agg(
                        jsonb_build_object(
                            'id', p.rec_id,
                            'period_number', p.period_number,
                            'subject_id', p.subject_id,
                            'subject_name', p.subject_name,
                            'subject_code', p.subject_code,
                            'subject_color', p.subject_color,
                            'status', p.status,
                            'remarks', p.remarks,
                            'marked_by_name', p.marked_by_name,
                            'is_locked', p.is_locked,
                            'is_overridden', p.is_overridden
                        ) ORDER BY p.period_number ASC, p.subject_name ASC
                    )
                    FROM _tmp_stu_periods p
                    WHERE p.att_date = cd.dt
                ), '[]'::JSONB),
                'leave_info', (
                    SELECT jsonb_build_object(
                        'id', la.id,
                        'status', la.status,
                        'leave_type', COALESCE(la.leave_type, 'Leave'),
                        'reason', COALESCE(la.reason, ''),
                        'request_code', COALESCE(la.request_code, '')
                    )
                    FROM public.leave_applications la
                    WHERE la.school_id = p_school_id
                      AND la.applicant_id = p_student_id
                      AND LOWER(COALESCE(la.status, '')) IN ('approved', 'pending', 'active')
                      AND cd.dt BETWEEN la.start_date AND la.end_date
                    ORDER BY la.created_at DESC
                    LIMIT 1
                )
            ) ORDER BY cd.dt ASC
        ),
        '[]'::JSONB
    )
    INTO v_calendar_days
    FROM cal_dates cd
    LEFT JOIN _tmp_stu_daily d ON d.att_date = cd.dt;

    -- 9. Unified Detailed Attendance Grid (Daily + Period combined, filtered & paginated)
    WITH combined AS (
        SELECT
            d.rec_id AS id,
            d.att_date AS date,
            'DAILY'::TEXT AS record_scope,
            NULL::INT AS period_number,
            NULL::UUID AS subject_id,
            'Full Day Attendance'::TEXT AS subject_name,
            'DAILY'::TEXT AS subject_code,
            '#4F46E5'::TEXT AS subject_color,
            d.status,
            d.remarks,
            d.marked_by_name,
            d.is_locked,
            d.is_overridden,
            d.override_reason,
            d.source,
            d.updated_at
        FROM _tmp_stu_daily d
        WHERE p_subject_id IS NULL

        UNION ALL

        SELECT
            p.rec_id AS id,
            p.att_date AS date,
            'PERIOD'::TEXT AS record_scope,
            p.period_number,
            p.subject_id,
            p.subject_name,
            p.subject_code,
            p.subject_color,
            p.status,
            p.remarks,
            p.marked_by_name,
            p.is_locked,
            p.is_overridden,
            p.override_reason,
            p.source,
            p.updated_at
        FROM _tmp_stu_periods p
        WHERE (p_subject_id IS NULL OR p.subject_id = p_subject_id)
    ),
    filtered AS (
        SELECT c.*
        FROM combined c
        WHERE (p_start_date IS NULL OR c.date >= p_start_date)
          AND (p_end_date IS NULL OR c.date <= p_end_date)
          AND (v_filter_status = 'ALL' OR c.status = v_filter_status)
          AND (
              v_search = ''
              OR LOWER(c.subject_name) LIKE '%' || v_search || '%'
              OR LOWER(c.remarks) LIKE '%' || v_search || '%'
              OR LOWER(c.marked_by_name) LIKE '%' || v_search || '%'
              OR LOWER(c.status) LIKE '%' || v_search || '%'
              OR TO_CHAR(c.date, 'YYYY-MM-DD') LIKE '%' || v_search || '%'
          )
    ),
    counted AS (
        SELECT COUNT(*)::INT AS cnt FROM filtered
    ),
    paged AS (
        SELECT f.*
        FROM filtered f
        ORDER BY f.date DESC, CASE WHEN f.record_scope = 'DAILY' THEN 0 ELSE 1 END ASC, COALESCE(f.period_number, 0) ASC
        LIMIT v_size OFFSET v_offset
    )
    SELECT
        COALESCE((SELECT cnt FROM counted), 0),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', r.id,
                    'date', TO_CHAR(r.date, 'YYYY-MM-DD'),
                    'formatted_date', TO_CHAR(r.date, 'DD Mon YYYY'),
                    'day_name', TO_CHAR(r.date, 'Dy'),
                    'record_scope', r.record_scope,
                    'period_number', r.period_number,
                    'subject_name', CASE
                        WHEN r.record_scope = 'PERIOD' AND r.period_number IS NOT NULL
                        THEN 'P' || r.period_number || ' • ' || r.subject_name
                        ELSE r.subject_name
                    END,
                    'raw_subject_name', r.subject_name,
                    'subject_id', r.subject_id,
                    'subject_code', r.subject_code,
                    'subject_color', r.subject_color,
                    'status', LOWER(r.status),
                    'status_upper', r.status,
                    'remarks', r.remarks,
                    'marked_by_name', r.marked_by_name,
                    'is_locked', r.is_locked,
                    'is_overridden', r.is_overridden,
                    'override_reason', r.override_reason,
                    'source', r.source,
                    'updated_at', r.updated_at,
                    'can_request_correction', (r.status IN ('ABSENT', 'LATE', 'HALF_DAY') AND r.date <= CURRENT_DATE)
                )
            ),
            '[]'::JSONB
        )
    INTO v_total_filtered, v_records
    FROM paged r;

    v_total_pages := CASE WHEN v_total_filtered > 0 THEN CEIL(v_total_filtered::NUMERIC / v_size)::INT ELSE 1 END;

    -- 10. Today Live Status Card (synced live from Admin Daily + Period marks for CURRENT_DATE)
    SELECT jsonb_build_object(
        'date', TO_CHAR(CURRENT_DATE, 'YYYY-MM-DD'),
        'status', COALESCE((SELECT status FROM _tmp_stu_daily WHERE att_date = CURRENT_DATE LIMIT 1), 'NOT_MARKED'),
        'remarks', COALESCE((SELECT remarks FROM _tmp_stu_daily WHERE att_date = CURRENT_DATE LIMIT 1), ''),
        'marked_by_name', COALESCE((SELECT marked_by_name FROM _tmp_stu_daily WHERE att_date = CURRENT_DATE LIMIT 1), ''),
        'is_locked', COALESCE((SELECT is_locked FROM _tmp_stu_daily WHERE att_date = CURRENT_DATE LIMIT 1), FALSE),
        'is_overridden', COALESCE((SELECT is_overridden FROM _tmp_stu_daily WHERE att_date = CURRENT_DATE LIMIT 1), FALSE),
        'periods', COALESCE((
            SELECT jsonb_agg(
                jsonb_build_object(
                    'period_number', p.period_number,
                    'subject_name', p.subject_name,
                    'subject_color', p.subject_color,
                    'status', p.status,
                    'remarks', p.remarks,
                    'marked_by_name', p.marked_by_name
                ) ORDER BY p.period_number ASC
            )
            FROM _tmp_stu_periods p
            WHERE p.att_date = CURRENT_DATE
        ), '[]'::JSONB)
    )
    INTO v_today_summary;

    -- 11. Student Correction Requests & Pending Count
    SELECT
        COUNT(*) FILTER (WHERE UPPER(cr.status) = 'PENDING')::INT,
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', cr.id,
                    'request_code', cr.request_code,
                    'attendance_date', TO_CHAR(cr.attendance_date, 'YYYY-MM-DD'),
                    'formatted_date', TO_CHAR(cr.attendance_date, 'DD Mon YYYY'),
                    'scope', cr.scope,
                    'period_number', cr.period_number,
                    'subject_id', cr.subject_id,
                    'subject_name', COALESCE(cr.subject_name, 'Full Day'),
                    'current_status', cr.current_status,
                    'requested_status', cr.requested_status,
                    'reason', cr.reason,
                    'status', cr.status,
                    'admin_remarks', COALESCE(cr.admin_remarks, ''),
                    'reviewed_by_name', COALESCE(pr.full_name, ''),
                    'reviewed_at', cr.reviewed_at,
                    'created_at', cr.created_at
                ) ORDER BY cr.created_at DESC
            ),
            '[]'::JSONB
        )
    INTO v_corr_pending, v_corrections
    FROM public.attendance_correction_requests cr
    LEFT JOIN public.profiles pr ON pr.id = cr.reviewed_by
    WHERE cr.school_id = p_school_id AND cr.student_id = p_student_id;

    -- 12. Recent Leave Applications Linked to Attendance
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', la.id,
                'request_code', COALESCE(la.request_code, ''),
                'leave_type', COALESCE(la.leave_type, 'Leave'),
                'start_date', TO_CHAR(la.start_date, 'YYYY-MM-DD'),
                'end_date', TO_CHAR(la.end_date, 'YYYY-MM-DD'),
                'duration_days', COALESCE(la.duration_days, (la.end_date - la.start_date + 1)),
                'status', UPPER(COALESCE(la.status, 'PENDING')),
                'reason', COALESCE(la.reason, ''),
                'remarks', COALESCE(la.remarks, la.rejection_reason, '')
            ) ORDER BY la.created_at DESC
        ),
        '[]'::JSONB
    )
    INTO v_recent_leaves
    FROM (
        SELECT *
        FROM public.leave_applications
        WHERE school_id = p_school_id AND applicant_id = p_student_id
        ORDER BY created_at DESC
        LIMIT 8
    ) la;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', p_school_id,
        'data', jsonb_build_object(
            'profile', jsonb_build_object(
                'id', v_profile.id,
                'full_name', v_profile.full_name,
                'email', v_profile.email,
                'avatar_url', v_profile.avatar_url,
                'admission_number', v_profile.admission_number,
                'class_id', v_profile.class_id,
                'class_name', v_profile.class_name,
                'section_id', v_profile.section_id,
                'section_name', v_profile.section_name,
                'roll_number', v_profile.roll_number
            ),
            'settings', v_settings,
            'today', v_today_summary,
            'summary', jsonb_build_object(
                'overall_pct', v_overall_pct,
                'present_days', v_present_days,
                'absent_days', v_absent_days,
                'late_days', v_late_days,
                'half_days', v_half_days,
                'leave_days', v_leave_days,
                'void_days', v_void_days,
                'total_days', v_total_days,
                'valid_days', v_valid_days,
                'has_records', (v_valid_days > 0),
                'standing', v_standing,
                'min_required_pct', v_min_required,
                'classes_needed_for_75', v_classes_needed,
                'safe_buffer_days', v_safe_buffer,
                'current_streak', v_current_streak,
                'best_streak', v_best_streak,
                'pending_corrections', COALESCE(v_corr_pending, 0)
            ),
            'calendar', jsonb_build_object(
                'year', v_cal_year,
                'month', v_cal_month,
                'days', v_calendar_days
            ),
            'subject_wise', v_subject_wise,
            'available_subjects', v_available_subjects,
            'monthly', v_monthly,
            'day_of_week', v_day_of_week,
            'records', v_records,
            'pagination', jsonb_build_object(
                'page', v_page,
                'page_size', v_size,
                'total_count', v_total_filtered,
                'total_pages', v_total_pages
            ),
            'correction_requests', COALESCE(v_corrections, '[]'::JSONB),
            'recent_leaves', COALESCE(v_recent_leaves, '[]'::JSONB)
        )
    );
END;
$$;


-- ============================================================================
-- 2. Student Submits Attendance Correction / Regularization Request
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_submit_attendance_correction_request(
    p_school_id UUID,
    p_student_id UUID,
    p_attendance_date DATE,
    p_scope TEXT DEFAULT 'DAILY',
    p_period_number INT DEFAULT NULL,
    p_subject_id UUID DEFAULT NULL,
    p_requested_status TEXT DEFAULT 'PRESENT',
    p_reason TEXT DEFAULT '',
    p_evidence_url TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_scope TEXT;
    v_req_status TEXT;
    v_cur_status TEXT := 'NOT_MARKED';
    v_class_id UUID;
    v_section_id UUID;
    v_subj_name TEXT;
    v_code TEXT;
    v_new_id UUID;
    v_stu_name TEXT;
BEGIN
    IF p_attendance_date IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Attendance date is required');
    END IF;
    IF p_attendance_date > CURRENT_DATE THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot request attendance correction for a future date');
    END IF;
    IF LENGTH(TRIM(COALESCE(p_reason, ''))) < 5 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Please provide a clear reason (at least 5 characters)');
    END IF;

    v_scope := UPPER(TRIM(COALESCE(NULLIF(p_scope, ''), 'DAILY')));
    IF v_scope NOT IN ('DAILY', 'PERIOD') THEN
        v_scope := 'DAILY';
    END IF;

    v_req_status := public.fn_norm_att_status(p_requested_status);
    IF v_req_status NOT IN ('PRESENT', 'LATE', 'HALF_DAY', 'ON_LEAVE') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid requested attendance status');
    END IF;

    SELECT
        COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Student'),
        sca.class_id,
        sca.section_id
    INTO v_stu_name, v_class_id, v_section_id
    FROM public.profiles p
    LEFT JOIN public.student_class_assignments sca
        ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
    WHERE p.id = p_student_id AND p.school_id = p_school_id
    LIMIT 1;

    IF v_stu_name IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Student profile not found in institute');
    END IF;

    -- Resolve current status & subject label
    IF v_scope = 'PERIOD' THEN
        SELECT
            public.fn_norm_att_status(apr.status),
            COALESCE(asub.name, lsub.name, 'Period ' || COALESCE(apr.period_number, p_period_number, 1))
        INTO v_cur_status, v_subj_name
        FROM public.attendance_period_records apr
        LEFT JOIN public.academic_subjects asub ON asub.id = apr.subject_id
        LEFT JOIN public.subjects lsub ON lsub.id = apr.subject_id
        WHERE apr.school_id = p_school_id
          AND apr.student_id = p_student_id
          AND apr.attendance_date = p_attendance_date
          AND (p_period_number IS NULL OR apr.period_number = p_period_number)
          AND (p_subject_id IS NULL OR apr.subject_id = p_subject_id)
        LIMIT 1;

        IF v_subj_name IS NULL AND p_subject_id IS NOT NULL THEN
            SELECT COALESCE(asub.name, lsub.name) INTO v_subj_name
            FROM public.academic_subjects asub
            FULL OUTER JOIN public.subjects lsub ON lsub.id = asub.id
            WHERE asub.id = p_subject_id OR lsub.id = p_subject_id
            LIMIT 1;
        END IF;
    ELSE
        SELECT public.fn_norm_att_status(adr.status)
        INTO v_cur_status
        FROM public.attendance_daily_records adr
        WHERE adr.school_id = p_school_id
          AND adr.student_id = p_student_id
          AND adr.attendance_date = p_attendance_date
        LIMIT 1;
    END IF;
    v_cur_status := COALESCE(v_cur_status, 'NOT_MARKED');

    -- Prevent duplicate pending request on same date/scope/period
    IF EXISTS (
        SELECT 1 FROM public.attendance_correction_requests cr
        WHERE cr.school_id = p_school_id
          AND cr.student_id = p_student_id
          AND cr.attendance_date = p_attendance_date
          AND cr.scope = v_scope
          AND COALESCE(cr.period_number, -1) = COALESCE(p_period_number, -1)
          AND UPPER(cr.status) = 'PENDING'
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'A pending correction request already exists for this date/period');
    END IF;

    v_code := 'COR-' || TO_CHAR(CURRENT_DATE, 'YYYYMMDD') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', '') FROM 1 FOR 4));

    INSERT INTO public.attendance_correction_requests (
        school_id, request_code, student_id, class_id, section_id,
        attendance_date, scope, period_number, subject_id, subject_name,
        current_status, requested_status, reason, evidence_url, status
    )
    VALUES (
        p_school_id, v_code, p_student_id, v_class_id, v_section_id,
        p_attendance_date, v_scope, p_period_number, p_subject_id, v_subj_name,
        v_cur_status, v_req_status, TRIM(p_reason), NULLIF(TRIM(COALESCE(p_evidence_url, '')), ''), 'PENDING'
    )
    RETURNING id INTO v_new_id;

    -- Notify School Admins so it surfaces cleanly
    INSERT INTO public.notifications (id, school_id, user_id, title, body, message, type, category, reference_id, reference_type, is_read, priority)
    SELECT
        gen_random_uuid(),
        p_school_id,
        adm.id,
        'Attendance Correction Request (' || v_code || ')',
        v_stu_name || ' requested ' || v_req_status || ' for ' || TO_CHAR(p_attendance_date, 'DD Mon YYYY'),
        v_stu_name || ' requested ' || v_req_status || ' for ' || TO_CHAR(p_attendance_date, 'DD Mon YYYY'),
        'info',
        'Attendance',
        v_new_id,
        'attendance_correction',
        FALSE,
        'normal'
    FROM public.profiles adm
    WHERE adm.school_id = p_school_id
      AND adm.role IN ('admin', 'super_admin')
    LIMIT 10;

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', v_new_id,
        'request_code', v_code,
        'message', 'Correction request submitted and routed to Admin Attendance Management'
    );
END;
$$;


-- ============================================================================
-- 3. Admin View: List Attendance Correction Requests with Filters & KPIs
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_attendance_correction_requests(
    p_school_id UUID,
    p_status TEXT DEFAULT 'ALL',
    p_class_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_status TEXT;
    v_search TEXT;
    v_page INT;
    v_size INT;
    v_offset INT;
    v_summary JSONB;
    v_items JSONB := '[]'::JSONB;
    v_total INT := 0;
BEGIN
    v_status := UPPER(TRIM(COALESCE(NULLIF(p_status, ''), 'ALL')));
    v_search := LOWER(TRIM(COALESCE(p_search, '')));
    v_page := GREATEST(COALESCE(p_page, 1), 1);
    v_size := GREATEST(LEAST(COALESCE(p_page_size, 20), 100), 5);
    v_offset := (v_page - 1) * v_size;

    SELECT jsonb_build_object(
        'total', COUNT(*)::INT,
        'pending', COUNT(*) FILTER (WHERE UPPER(status) = 'PENDING')::INT,
        'approved', COUNT(*) FILTER (WHERE UPPER(status) = 'APPROVED')::INT,
        'rejected', COUNT(*) FILTER (WHERE UPPER(status) = 'REJECTED')::INT
    )
    INTO v_summary
    FROM public.attendance_correction_requests
    WHERE school_id = p_school_id;

    WITH filtered AS (
        SELECT
            cr.*,
            COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Student') AS student_name,
            p.email AS student_email,
            p.avatar_url AS student_avatar,
            COALESCE(ac.name, p.class, 'Class') AS class_name,
            COALESCE(asec.name, '') AS section_name,
            COALESCE(sca.roll_number::TEXT, p.roll_number::TEXT, '') AS roll_number,
            COALESCE(rev.full_name, '') AS reviewed_by_name
        FROM public.attendance_correction_requests cr
        JOIN public.profiles p ON p.id = cr.student_id
        LEFT JOIN public.student_class_assignments sca
            ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = COALESCE(cr.class_id, sca.class_id)
        LEFT JOIN public.academic_sections asec ON asec.id = COALESCE(cr.section_id, sca.section_id)
        LEFT JOIN public.profiles rev ON rev.id = cr.reviewed_by
        WHERE cr.school_id = p_school_id
          AND (v_status = 'ALL' OR UPPER(cr.status) = v_status)
          AND (p_class_id IS NULL OR COALESCE(cr.class_id, sca.class_id) = p_class_id)
          AND (
              v_search = ''
              OR LOWER(COALESCE(p.full_name, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(cr.request_code, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(cr.reason, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(cr.subject_name, '')) LIKE '%' || v_search || '%'
          )
    ),
    counted AS (
        SELECT COUNT(*)::INT AS cnt FROM filtered
    ),
    paged AS (
        SELECT f.* FROM filtered f
        ORDER BY CASE WHEN UPPER(f.status) = 'PENDING' THEN 0 ELSE 1 END ASC, f.created_at DESC
        LIMIT v_size OFFSET v_offset
    )
    SELECT
        COALESCE((SELECT cnt FROM counted), 0),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', r.id,
                    'request_code', r.request_code,
                    'student_id', r.student_id,
                    'student_name', r.student_name,
                    'student_email', r.student_email,
                    'student_avatar', r.student_avatar,
                    'class_id', r.class_id,
                    'class_name', r.class_name,
                    'section_name', r.section_name,
                    'roll_number', r.roll_number,
                    'attendance_date', TO_CHAR(r.attendance_date, 'YYYY-MM-DD'),
                    'formatted_date', TO_CHAR(r.attendance_date, 'DD Mon YYYY'),
                    'scope', r.scope,
                    'period_number', r.period_number,
                    'subject_id', r.subject_id,
                    'subject_name', COALESCE(r.subject_name, 'Full Day'),
                    'current_status', r.current_status,
                    'requested_status', r.requested_status,
                    'reason', r.reason,
                    'status', r.status,
                    'admin_remarks', COALESCE(r.admin_remarks, ''),
                    'reviewed_by_name', r.reviewed_by_name,
                    'reviewed_at', r.reviewed_at,
                    'created_at', r.created_at
                )
            ),
            '[]'::JSONB
        )
    INTO v_total, v_items
    FROM paged r;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'summary', COALESCE(v_summary, jsonb_build_object('total', 0, 'pending', 0, 'approved', 0, 'rejected', 0)),
            'requests', v_items,
            'total_count', v_total,
            'page', v_page,
            'page_size', v_size,
            'total_pages', CASE WHEN v_total > 0 THEN CEIL(v_total::NUMERIC / v_size)::INT ELSE 1 END
        )
    );
END;
$$;


-- ============================================================================
-- 4. Admin Action: Approve / Reject Attendance Correction Request + Auto-Sync
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_process_attendance_correction_request(
    p_school_id UUID,
    p_admin_id UUID,
    p_request_id UUID,
    p_action TEXT,
    p_remarks TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_req RECORD;
    v_act TEXT;
    v_new_status TEXT;
    v_reason_text TEXT;
    v_daily_id UUID;
BEGIN
    v_act := UPPER(TRIM(COALESCE(p_action, '')));
    IF v_act NOT IN ('APPROVE', 'APPROVED', 'REJECT', 'REJECTED') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Action must be APPROVE or REJECT');
    END IF;

    SELECT * INTO v_req
    FROM public.attendance_correction_requests
    WHERE id = p_request_id AND school_id = p_school_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Correction request not found');
    END IF;

    IF UPPER(v_req.status) IN ('APPROVED', 'REJECTED') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Request has already been processed (' || v_req.status || ')');
    END IF;

    v_new_status := CASE WHEN v_act LIKE 'APPROV%' THEN 'APPROVED' ELSE 'REJECTED' END;
    v_reason_text := COALESCE(NULLIF(TRIM(p_remarks), ''), 'Processed via Attendance Correction (' || v_req.request_code || ')');

    UPDATE public.attendance_correction_requests
    SET status = v_new_status,
        admin_remarks = NULLIF(TRIM(COALESCE(p_remarks, '')), ''),
        reviewed_by = p_admin_id,
        reviewed_at = NOW(),
        updated_at = NOW()
    WHERE id = p_request_id;

    IF v_new_status = 'APPROVED' THEN
        IF UPPER(v_req.scope) = 'PERIOD' THEN
            -- Update existing period row or insert corrected period attendance row
            UPDATE public.attendance_period_records
            SET status = v_req.requested_status,
                remarks = COALESCE(NULLIF(remarks, ''), '') || CASE WHEN COALESCE(remarks, '') <> '' THEN ' | ' ELSE '' END || 'Corrected (' || v_req.request_code || ')',
                is_overridden = TRUE,
                override_reason = v_reason_text,
                overridden_by = p_admin_id,
                updated_by = p_admin_id,
                updated_at = NOW()
            WHERE school_id = p_school_id
              AND student_id = v_req.student_id
              AND attendance_date = v_req.attendance_date
              AND (v_req.period_number IS NULL OR period_number = v_req.period_number)
              AND (v_req.subject_id IS NULL OR subject_id = v_req.subject_id);

            IF NOT FOUND THEN
                INSERT INTO public.attendance_period_records (
                    school_id, student_id, class_id, section_id, subject_id,
                    attendance_date, period_number, status, remarks,
                    is_overridden, override_reason, overridden_by, created_by, updated_by
                )
                VALUES (
                    p_school_id, v_req.student_id, v_req.class_id, v_req.section_id, v_req.subject_id,
                    v_req.attendance_date, COALESCE(v_req.period_number, 1), v_req.requested_status, v_reason_text,
                    TRUE, v_reason_text, p_admin_id, p_admin_id, p_admin_id
                );
            END IF;
        ELSE
            -- Upsert master daily attendance record
            INSERT INTO public.attendance_daily_records (
                school_id, student_id, class_id, section_id, attendance_date,
                status, remarks, is_all_day, is_overridden, override_reason,
                created_by, updated_by
            )
            VALUES (
                p_school_id, v_req.student_id, v_req.class_id, v_req.section_id, v_req.attendance_date,
                v_req.requested_status, v_reason_text, TRUE, TRUE, v_reason_text,
                p_admin_id, p_admin_id
            )
            ON CONFLICT (school_id, student_id, attendance_date) DO UPDATE
            SET status = EXCLUDED.status,
                remarks = EXCLUDED.remarks,
                is_overridden = TRUE,
                override_reason = EXCLUDED.override_reason,
                updated_by = p_admin_id,
                updated_at = NOW()
            RETURNING id INTO v_daily_id;
        END IF;

        INSERT INTO public.attendance_audit_logs (
            school_id, record_type, record_id, user_id, action, old_value, new_value, reason
        )
        VALUES (
            p_school_id,
            UPPER(v_req.scope),
            COALESCE(v_daily_id, v_req.id),
            p_admin_id,
            'OVERRIDE',
            jsonb_build_object('status', v_req.current_status, 'date', v_req.attendance_date),
            jsonb_build_object('status', v_req.requested_status, 'request_code', v_req.request_code),
            v_reason_text
        );
    END IF;

    -- Notify Student
    INSERT INTO public.notifications (id, school_id, user_id, title, body, message, type, category, reference_id, reference_type, is_read, priority)
    VALUES (
        gen_random_uuid(),
        p_school_id,
        v_req.student_id,
        'Attendance Correction ' || v_new_status || ' (' || v_req.request_code || ')',
        'Your request for ' || TO_CHAR(v_req.attendance_date, 'DD Mon YYYY') || ' was ' || LOWER(v_new_status) ||
            CASE WHEN NULLIF(TRIM(COALESCE(p_remarks, '')), '') IS NOT NULL THEN ': ' || TRIM(p_remarks) ELSE '' END,
        'Your request for ' || TO_CHAR(v_req.attendance_date, 'DD Mon YYYY') || ' was ' || LOWER(v_new_status),
        CASE WHEN v_new_status = 'APPROVED' THEN 'success' ELSE 'warning' END,
        'Attendance',
        v_req.id,
        'attendance_correction',
        FALSE,
        'normal'
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'status', v_new_status,
        'request_code', v_req.request_code,
        'message', 'Correction request ' || LOWER(v_new_status)
    );
END;
$$;
