-- ============================================================================
-- Migration 621: Message Queue Stored Procedures & Functions
-- Implements all business-critical DB operations in PostgreSQL functions:
--   - Phone & contact normalization & masking
--   - Dashboard KPIs & Channel tab counters
--   - Server-side paginated listing (defaulting to Pending / In-Queue)
--   - Audience resolution from existing profiles/classes/departments
--   - Enqueueing with dynamic variable validation & opt-out suppression
--   - Atomic worker job claiming (FOR UPDATE SKIP LOCKED) + rate limiting + budgets
--   - Delivery attempt recording, exponential backoff retries & Dead Letter
--   - SMS Gateway sender SIM verification & delivery event synchronization
--   - Fee Invoice & Staff Salary notification queue integration
--   - Recurring schedule creation & due-occurrence generation
--   - Cost & usage analytics + System Config channel integration
-- ============================================================================

-- 1. Helper: Normalize phone to last 10 digits or E.164 for reliable matching
CREATE OR REPLACE FUNCTION public.fn_comm_normalize_phone(p_raw TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_clean TEXT;
BEGIN
    IF p_raw IS NULL OR TRIM(p_raw) = '' THEN
        RETURN NULL;
    END IF;
    v_clean := regexp_replace(TRIM(p_raw), '[\s\-\(\)\.]', '', 'g');
    IF v_clean ~ '^[6-9]\d{9}$' THEN
        RETURN '+91' || v_clean;
    ELSIF v_clean ~ '^0[6-9]\d{9}$' THEN
        RETURN '+91' || SUBSTRING(v_clean FROM 2);
    ELSIF v_clean ~ '^91[6-9]\d{9}$' THEN
        RETURN '+' || v_clean;
    END IF;
    RETURN v_clean;
END;
$$;

-- 2. Helper: Mask contact (phone or email) for grid display
CREATE OR REPLACE FUNCTION public.fn_comm_mask_contact(p_contact TEXT, p_channel TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_at_pos INT;
    v_local TEXT;
    v_domain TEXT;
    v_len INT;
BEGIN
    IF p_contact IS NULL OR TRIM(p_contact) = '' THEN
        RETURN '-';
    END IF;
    IF UPPER(COALESCE(p_channel, '')) = 'EMAIL' OR POSITION('@' IN p_contact) > 0 THEN
        v_at_pos := POSITION('@' IN p_contact);
        v_local := SUBSTRING(p_contact FROM 1 FOR v_at_pos - 1);
        v_domain := SUBSTRING(p_contact FROM v_at_pos);
        IF LENGTH(v_local) <= 2 THEN
            RETURN LEFT(v_local, 1) || '***' || v_domain;
        END IF;
        RETURN LEFT(v_local, 2) || '***' || RIGHT(v_local, 1) || v_domain;
    END IF;
    v_len := LENGTH(p_contact);
    IF v_len <= 4 THEN
        RETURN p_contact;
    END IF;
    RETURN LEFT(p_contact, LEAST(3, v_len - 4)) || REPEAT('*', GREATEST(2, v_len - 7)) || RIGHT(p_contact, 4);
END;
$$;

-- 3. Helper: Resolve effective sender identity & provider config for a channel
CREATE OR REPLACE FUNCTION public.fn_mq_resolve_channel_config(
    p_school_id UUID,
    p_channel TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cfg RECORD;
    v_sys JSONB;
    v_ch TEXT := UPPER(TRIM(COALESCE(p_channel, 'EMAIL')));
    v_sender TEXT;
    v_provider TEXT;
    v_is_configured BOOLEAN := FALSE;
    v_is_enabled BOOLEAN := TRUE;
BEGIN
    SELECT * INTO v_cfg
    FROM public.communication_channel_configs
    WHERE channel = v_ch AND (school_id = p_school_id OR school_id IS NULL)
    ORDER BY (school_id IS NOT NULL) DESC
    LIMIT 1;

    SELECT email_sms_settings INTO v_sys
    FROM public.system_configurations
    WHERE school_id = p_school_id OR school_id IS NULL
    ORDER BY (school_id IS NOT NULL) DESC
    LIMIT 1;

    IF v_cfg.id IS NOT NULL THEN
        v_is_enabled := v_cfg.is_enabled;
        v_is_configured := v_cfg.is_configured;
        v_provider := v_cfg.provider_name;
        IF v_ch = 'EMAIL' THEN
            v_sender := COALESCE(NULLIF(v_cfg.sender_email, ''), NULLIF(v_cfg.smtp_user, ''), NULLIF(v_sys->>'sender_email', ''), NULLIF(v_sys->>'smtp_user', ''));
            IF v_sender IS NOT NULL OR NULLIF(COALESCE(v_cfg.smtp_host, v_sys->>'smtp_host'), '') IS NOT NULL THEN
                v_is_configured := TRUE;
            END IF;
        ELSIF v_ch = 'SMS' THEN
            v_sender := COALESCE(NULLIF(v_cfg.sms_sender_number, ''), NULLIF(v_sys->>'sms_sender_number', ''), NULLIF(v_sys->>'twilio_sender', ''));
        ELSIF v_ch = 'WHATSAPP' THEN
            v_sender := COALESCE(NULLIF(v_cfg.whatsapp_sender_number, ''), NULLIF(v_sys->>'whatsapp_sender_number', ''));
        ELSIF v_ch = 'IN_APP' THEN
            v_sender := 'EduSHAMIIT System';
            v_is_configured := TRUE;
        ELSE
            v_sender := COALESCE(NULLIF(v_cfg.sender_name, ''), 'EduSHAMIIT');
        END IF;
    ELSE
        v_provider := v_ch;
        v_sender := CASE
            WHEN v_ch = 'EMAIL' THEN COALESCE(v_sys->>'sender_email', v_sys->>'smtp_user')
            WHEN v_ch = 'SMS' THEN COALESCE(v_sys->>'sms_sender_number', v_sys->>'twilio_sender')
            WHEN v_ch = 'IN_APP' THEN 'EduSHAMIIT System'
            ELSE 'EduSHAMIIT'
        END;
        v_is_configured := (v_ch IN ('EMAIL', 'IN_APP'));
    END IF;

    RETURN jsonb_build_object(
        'channel', v_ch,
        'provider_code', COALESCE(v_cfg.provider_code, v_ch),
        'provider_name', COALESCE(v_provider, v_ch),
        'sender_identity', v_sender,
        'is_enabled', v_is_enabled,
        'is_configured', v_is_configured,
        'connection_status', COALESCE(v_cfg.connection_status, CASE WHEN v_is_configured THEN 'CONNECTED' ELSE 'NOT_CONFIGURED' END),
        'rate_limit_count', COALESCE(v_cfg.rate_limit_count, 60),
        'rate_limit_interval', COALESCE(v_cfg.rate_limit_interval, 'MINUTE'),
        'daily_quota', COALESCE(v_cfg.daily_quota, 5000),
        'monthly_quota', COALESCE(v_cfg.monthly_quota, 100000),
        'daily_budget', COALESCE(v_cfg.daily_budget, 500),
        'monthly_budget', COALESCE(v_cfg.monthly_budget, 10000),
        'cost_per_unit', COALESCE(v_cfg.cost_per_unit, 0),
        'sms_gateway_device_id', v_cfg.sms_gateway_device_id,
        'sms_gateway_subscription_id', v_cfg.sms_gateway_subscription_id,
        'smtp_host', COALESCE(NULLIF(v_cfg.smtp_host, ''), v_sys->>'smtp_host'),
        'smtp_port', COALESCE(v_cfg.smtp_port, NULLIF(v_sys->>'smtp_port', '')::INT, 587),
        'smtp_encryption', COALESCE(NULLIF(v_cfg.smtp_encryption, ''), v_sys->>'smtp_encryption', 'STARTTLS'),
        'smtp_user', COALESCE(NULLIF(v_cfg.smtp_user, ''), v_sys->>'smtp_user'),
        'sender_name', COALESCE(NULLIF(v_cfg.sender_name, ''), v_sys->>'sender_name', 'EduSHAMIIT ERP'),
        'reply_to_email', COALESCE(NULLIF(v_cfg.reply_to_email, ''), v_sys->>'reply_to_email')
    );
END;
$$;

-- 4. Verify if a sender mobile number has an active connected SIM in shamiit_sms_gateway
CREATE OR REPLACE FUNCTION public.fn_mq_verify_sms_gateway_sender(
    p_school_id UUID,
    p_phone_number TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_norm TEXT;
    v_last10 TEXT;
    v_rec RECORD;
    v_all_sims JSONB;
BEGIN
    v_norm := public.fn_comm_normalize_phone(p_phone_number);
    v_last10 := RIGHT(regexp_replace(COALESCE(p_phone_number, ''), '\D', '', 'g'), 10);

    SELECT
        s.device_id,
        s.subscription_id,
        s.sim_slot_index,
        s.carrier_name,
        s.display_name,
        s.phone_number,
        s.sim_state,
        s.signal_strength_dbm,
        s.signal_level,
        s.signal_label,
        s.is_active,
        s.usage_mode,
        s.last_seen_at,
        d.device_name,
        d.model,
        d.manufacturer,
        d.is_online,
        d.battery_level,
        d.last_heartbeat_at,
        (d.is_online AND d.last_heartbeat_at > NOW() - INTERVAL '5 minutes') AS is_recently_online
    INTO v_rec
    FROM public.sms_gateway_sims s
    JOIN public.sms_gateway_devices d ON d.device_id = s.device_id
    WHERE (p_school_id IS NULL OR s.school_id = p_school_id)
      AND (
          public.fn_comm_normalize_phone(s.phone_number) = v_norm
          OR (LENGTH(v_last10) = 10 AND RIGHT(regexp_replace(COALESCE(s.phone_number, ''), '\D', '', 'g'), 10) = v_last10)
      )
    ORDER BY s.is_active DESC, d.is_online DESC, d.last_heartbeat_at DESC NULLS LAST
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'device_id', s.device_id,
        'device_name', d.device_name,
        'model', d.model,
        'is_online', d.is_online,
        'last_heartbeat_at', d.last_heartbeat_at,
        'subscription_id', s.subscription_id,
        'sim_slot_index', s.sim_slot_index,
        'carrier_name', s.carrier_name,
        'phone_number', s.phone_number,
        'sim_state', s.sim_state,
        'is_active', s.is_active,
        'usage_mode', s.usage_mode,
        'signal_label', s.signal_label
    ) ORDER BY d.is_online DESC, s.sim_slot_index ASC), '[]'::JSONB)
    INTO v_all_sims
    FROM public.sms_gateway_sims s
    JOIN public.sms_gateway_devices d ON d.device_id = s.device_id
    WHERE (p_school_id IS NULL OR s.school_id = p_school_id);

    IF v_rec.device_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', true,
            'matched', false,
            'connected', false,
            'normalized_number', v_norm,
            'message', 'No SIM registered with mobile number ' || COALESCE(v_norm, p_phone_number) || ' is currently synced in shamiit_sms_gateway.',
            'available_sims', v_all_sims
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'matched', true,
        'connected', (v_rec.is_active AND v_rec.usage_mode <> 'RECEIVE_ONLY' AND (v_rec.is_online OR v_rec.is_recently_online)),
        'can_send', (v_rec.is_active AND v_rec.usage_mode <> 'RECEIVE_ONLY'),
        'normalized_number', v_norm,
        'device_id', v_rec.device_id,
        'device_name', v_rec.device_name,
        'model', v_rec.model,
        'is_online', v_rec.is_online,
        'is_recently_online', v_rec.is_recently_online,
        'last_heartbeat_at', v_rec.last_heartbeat_at,
        'subscription_id', v_rec.subscription_id,
        'sim_slot_index', v_rec.sim_slot_index,
        'carrier_name', v_rec.carrier_name,
        'sim_state', v_rec.sim_state,
        'is_active', v_rec.is_active,
        'usage_mode', v_rec.usage_mode,
        'signal_label', v_rec.signal_label,
        'message', CASE
            WHEN NOT v_rec.is_active THEN 'SIM is registered on ' || COALESCE(v_rec.device_name, v_rec.device_id) || ' but currently inactive (' || COALESCE(v_rec.sim_state, 'ABSENT') || ').'
            WHEN v_rec.usage_mode = 'RECEIVE_ONLY' THEN 'SIM is marked RECEIVE_ONLY on device ' || COALESCE(v_rec.device_name, v_rec.device_id) || '.'
            WHEN v_rec.is_online THEN 'Connected & Ready: SIM ' || (v_rec.sim_slot_index + 1) || ' (' || COALESCE(v_rec.carrier_name, 'Carrier') || ') on ' || COALESCE(v_rec.device_name, v_rec.device_id) || '.'
            ELSE 'SIM registered on ' || COALESCE(v_rec.device_name, v_rec.device_id) || ' (device currently offline — messages will queue until device reconnects).'
        END,
        'available_sims', v_all_sims
    );
END;
$$;

-- 5. Dashboard KPIs & Channel Statistics
CREATE OR REPLACE FUNCTION public.fn_mq_get_dashboard(
    p_school_id UUID,
    p_channel TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ch TEXT := NULLIF(UPPER(TRIM(COALESCE(p_channel, ''))), '');
    v_kpis JSONB;
    v_channels JSONB;
BEGIN
    IF v_ch = 'ALL' THEN v_ch := NULL; END IF;

    SELECT jsonb_build_object(
        'total_queued', COUNT(*) FILTER (WHERE status IN ('QUEUED', 'SCHEDULED', 'PROCESSING', 'SUBMITTED_TO_PROVIDER', 'RETRY_PENDING', 'AWAITING_APPROVAL')),
        'pending_only', COUNT(*) FILTER (WHERE status IN ('QUEUED', 'RETRY_PENDING', 'AWAITING_APPROVAL')),
        'delivered', COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ')),
        'scheduled', COUNT(*) FILTER (WHERE status = 'SCHEDULED'),
        'in_progress', COUNT(*) FILTER (WHERE status IN ('PROCESSING', 'SUBMITTED_TO_PROVIDER')),
        'failed', COUNT(*) FILTER (WHERE status IN ('FAILED', 'DEAD_LETTER')),
        'dead_letter', COUNT(*) FILTER (WHERE status = 'DEAD_LETTER'),
        'cancelled', COUNT(*) FILTER (WHERE status = 'CANCELLED'),
        'drafts', COUNT(*) FILTER (WHERE status = 'DRAFT'),
        'suppressed', COUNT(*) FILTER (WHERE status = 'SUPPRESSED'),
        'total_all', COUNT(*),
        'delivery_success_pct', CASE
            WHEN COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ', 'FAILED', 'DEAD_LETTER')) = 0 THEN 100.0
            ELSE ROUND(
                (COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ'))::NUMERIC * 100.0) /
                COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ', 'FAILED', 'DEAD_LETTER'))::NUMERIC,
                1
            )
        END
    ) INTO v_kpis
    FROM public.communication_message_queue
    WHERE school_id = p_school_id
      AND (v_ch IS NULL OR (v_ch = 'OTHER' AND channel NOT IN ('EMAIL','SMS','WHATSAPP','IN_APP','PUSH')) OR channel = v_ch);

    WITH chan_list AS (
        SELECT unnest(ARRAY['EMAIL','SMS','WHATSAPP','IN_APP','PUSH','OTHER']) AS ch
    ),
    agg AS (
        SELECT
            CASE WHEN channel IN ('EMAIL','SMS','WHATSAPP','IN_APP','PUSH') THEN channel ELSE 'OTHER' END AS ch,
            COUNT(*) AS total_count,
            COUNT(*) FILTER (WHERE status IN ('QUEUED', 'SCHEDULED', 'PROCESSING', 'SUBMITTED_TO_PROVIDER', 'RETRY_PENDING', 'AWAITING_APPROVAL')) AS active_queue_count,
            COUNT(*) FILTER (WHERE status IN ('QUEUED', 'RETRY_PENDING')) AS pending_count,
            COUNT(*) FILTER (WHERE status = 'SCHEDULED') AS scheduled_count,
            COUNT(*) FILTER (WHERE status IN ('PROCESSING', 'SUBMITTED_TO_PROVIDER')) AS processing_count,
            COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ')) AS delivered_count,
            COUNT(*) FILTER (WHERE status IN ('FAILED', 'DEAD_LETTER')) AS failed_count,
            COUNT(*) FILTER (WHERE status = 'CANCELLED') AS cancelled_count
        FROM public.communication_message_queue
        WHERE school_id = p_school_id
        GROUP BY 1
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'channel', c.ch,
        'total_count', COALESCE(a.total_count, 0),
        'active_queue_count', COALESCE(a.active_queue_count, 0),
        'pending_count', COALESCE(a.pending_count, 0),
        'scheduled_count', COALESCE(a.scheduled_count, 0),
        'processing_count', COALESCE(a.processing_count, 0),
        'delivered_count', COALESCE(a.delivered_count, 0),
        'failed_count', COALESCE(a.failed_count, 0),
        'cancelled_count', COALESCE(a.cancelled_count, 0),
        'config', public.fn_mq_resolve_channel_config(p_school_id, c.ch)
    ) ORDER BY array_position(ARRAY['EMAIL','SMS','WHATSAPP','IN_APP','PUSH','OTHER'], c.ch)), '[]'::JSONB)
    INTO v_channels
    FROM chan_list c
    LEFT JOIN agg a ON a.ch = c.ch;

    RETURN jsonb_build_object(
        'success', true,
        'kpis', v_kpis,
        'channels', v_channels
    );
END;
$$;

-- 6. Server-side Paginated Queue Listing
-- NOTE: When p_status is NULL or 'PENDING_QUEUE' (default UI state), excludes DELIVERED/READ/CANCELLED/EXPIRED/SUPPRESSED
-- so user only sees Pending / In-Queue messages by default, and can filter for Delivered/All/Failed anytime.
CREATE OR REPLACE FUNCTION public.fn_mq_list_messages(
    p_school_id UUID,
    p_channel TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'PENDING_QUEUE',
    p_recipient_type TEXT DEFAULT NULL,
    p_message_type TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_schedule_mode TEXT DEFAULT NULL,
    p_frequency TEXT DEFAULT NULL,
    p_campus_id UUID DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_created_by UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_from_date TIMESTAMPTZ DEFAULT NULL,
    p_to_date TIMESTAMPTZ DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'DESC',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ch TEXT := NULLIF(UPPER(TRIM(COALESCE(p_channel, ''))), '');
    v_st TEXT := NULLIF(UPPER(TRIM(COALESCE(p_status, 'PENDING_QUEUE'))), '');
    v_rt TEXT := NULLIF(UPPER(TRIM(COALESCE(p_recipient_type, ''))), '');
    v_mt TEXT := NULLIF(UPPER(TRIM(COALESCE(p_message_type, ''))), '');
    v_pr TEXT := NULLIF(UPPER(TRIM(COALESCE(p_priority, ''))), '');
    v_sm TEXT := NULLIF(UPPER(TRIM(COALESCE(p_schedule_mode, ''))), '');
    v_fr TEXT := NULLIF(UPPER(TRIM(COALESCE(p_frequency, ''))), '');
    v_q TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_cls TEXT := NULLIF(TRIM(COALESCE(p_class_name, '')), '');
    v_sec TEXT := NULLIF(TRIM(COALESCE(p_section_name, '')), '');
    v_dept TEXT := NULLIF(TRIM(COALESCE(p_department, '')), '');
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * GREATEST(1, COALESCE(p_page_size, 10)));
    v_limit INT := LEAST(200, GREATEST(1, COALESCE(p_page_size, 10)));
    v_total BIGINT := 0;
    v_items JSONB;
    v_sort_col TEXT := LOWER(TRIM(COALESCE(p_sort_by, 'created_at')));
    v_sort_dir TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_order_clause TEXT;
BEGIN
    IF v_ch IN ('ALL', 'ALL_MESSAGES') THEN v_ch := NULL; END IF;
    IF v_rt = 'ALL' THEN v_rt := NULL; END IF;
    IF v_mt = 'ALL' THEN v_mt := NULL; END IF;
    IF v_pr = 'ALL' THEN v_pr := NULL; END IF;
    IF v_sm = 'ALL' THEN v_sm := NULL; END IF;
    IF v_fr = 'ALL' THEN v_fr := NULL; END IF;

    v_order_clause := CASE v_sort_col
        WHEN 'queue_code' THEN 'm.queue_code ' || v_sort_dir
        WHEN 'channel' THEN 'm.channel ' || v_sort_dir || ', m.created_at DESC'
        WHEN 'message_title' THEN 'm.message_title ' || v_sort_dir || ', m.created_at DESC'
        WHEN 'recipient_name' THEN 'm.recipient_name ' || v_sort_dir || ', m.created_at DESC'
        WHEN 'scheduled_at' THEN 'm.scheduled_at ' || v_sort_dir || ', m.created_at DESC'
        WHEN 'priority' THEN 'CASE m.priority WHEN ''CRITICAL'' THEN 1 WHEN ''HIGH'' THEN 2 WHEN ''NORMAL'' THEN 3 ELSE 4 END ' || v_sort_dir || ', m.created_at DESC'
        WHEN 'status' THEN 'm.status ' || v_sort_dir || ', m.created_at DESC'
        WHEN 'attempt_count' THEN 'm.attempt_count ' || v_sort_dir || ', m.created_at DESC'
        ELSE 'm.created_at ' || v_sort_dir
    END;

    EXECUTE format($sql$
        SELECT COUNT(*)
        FROM public.communication_message_queue m
        WHERE m.school_id = $1
          AND ($2 IS NULL OR ($2 = 'OTHER' AND m.channel NOT IN ('EMAIL','SMS','WHATSAPP','IN_APP','PUSH')) OR m.channel = $2)
          AND (
              $3 = 'ALL'
              OR ($3 = 'PENDING_QUEUE' AND m.status IN ('DRAFT','AWAITING_APPROVAL','SCHEDULED','QUEUED','PROCESSING','SUBMITTED_TO_PROVIDER','RETRY_PENDING'))
              OR ($3 = 'IN_PROGRESS' AND m.status IN ('PROCESSING','SUBMITTED_TO_PROVIDER'))
              OR ($3 = 'FAILED_OR_DLQ' AND m.status IN ('FAILED','DEAD_LETTER'))
              OR ($3 = 'DELIVERED_ALL' AND m.status IN ('DELIVERED','READ'))
              OR (m.status = $3)
          )
          AND ($4 IS NULL OR UPPER(m.recipient_type) = $4)
          AND ($5 IS NULL OR UPPER(m.message_type) = $5)
          AND ($6 IS NULL OR UPPER(m.priority) = $6)
          AND ($7 IS NULL OR UPPER(m.schedule_mode) = $7)
          AND ($8 IS NULL OR UPPER(m.frequency) = $8)
          AND ($9 IS NULL OR m.campus_id = $9)
          AND ($10 IS NULL OR LOWER(COALESCE(m.recipient_class, '')) = LOWER($10))
          AND ($11 IS NULL OR LOWER(COALESCE(m.recipient_section, '')) = LOWER($11))
          AND ($12 IS NULL OR LOWER(COALESCE(m.recipient_department, '')) = LOWER($12))
          AND ($13 IS NULL OR m.created_by = $13)
          AND ($14 IS NULL OR (
              m.queue_code ILIKE '%%' || $14 || '%%'
              OR m.message_title ILIKE '%%' || $14 || '%%'
              OR m.message_body ILIKE '%%' || $14 || '%%'
              OR m.recipient_name ILIKE '%%' || $14 || '%%'
              OR COALESCE(m.recipient_contact, '') ILIKE '%%' || $14 || '%%'
          ))
          AND ($15 IS NULL OR m.created_at >= $15)
          AND ($16 IS NULL OR m.created_at <= $16)
    $sql$)
    INTO v_total
    USING p_school_id, v_ch, v_st, v_rt, v_mt, v_pr, v_sm, v_fr,
          p_campus_id, v_cls, v_sec, v_dept, p_created_by, v_q, p_from_date, p_to_date;

    EXECUTE format($sql$
        SELECT COALESCE(jsonb_agg(row_json), '[]'::JSONB)
        FROM (
            SELECT jsonb_build_object(
                'id', m.id,
                'queue_code', m.queue_code,
                'school_id', m.school_id,
                'campus_id', m.campus_id,
                'campus_name', c.name,
                'source_module', m.source_module,
                'source_entity_id', m.source_entity_id,
                'message_type', m.message_type,
                'channel', m.channel,
                'sender_identity', m.sender_identity,
                'recipient_user_id', m.recipient_user_id,
                'recipient_name', m.recipient_name,
                'recipient_type', m.recipient_type,
                'recipient_contact', public.fn_comm_mask_contact(m.recipient_contact, m.channel),
                'recipient_class', m.recipient_class,
                'recipient_section', m.recipient_section,
                'recipient_department', m.recipient_department,
                'message_title', m.message_title,
                'email_subject', m.email_subject,
                'message_body', LEFT(m.message_body, 220),
                'schedule_mode', m.schedule_mode,
                'scheduled_at', m.scheduled_at,
                'next_attempt_at', m.next_attempt_at,
                'frequency', m.frequency,
                'priority', m.priority,
                'status', m.status,
                'suppression_reason', m.suppression_reason,
                'attempt_count', m.attempt_count,
                'max_attempts', m.max_attempts,
                'last_attempt_at', m.last_attempt_at,
                'submitted_at', m.submitted_at,
                'delivered_at', m.delivered_at,
                'failed_at', m.failed_at,
                'cancelled_at', m.cancelled_at,
                'provider_name', m.provider_name,
                'provider_message_id', m.provider_message_id,
                'failure_category', m.failure_category,
                'failure_reason', m.failure_reason,
                'estimated_cost', m.estimated_cost,
                'actual_cost', m.actual_cost,
                'created_by', m.created_by,
                'created_by_name', p.full_name,
                'created_at', m.created_at,
                'updated_at', m.updated_at
            ) AS row_json
            FROM public.communication_message_queue m
            LEFT JOIN public.campuses c ON c.id = m.campus_id
            LEFT JOIN public.profiles p ON p.id = m.created_by
            WHERE m.school_id = $1
              AND ($2 IS NULL OR ($2 = 'OTHER' AND m.channel NOT IN ('EMAIL','SMS','WHATSAPP','IN_APP','PUSH')) OR m.channel = $2)
              AND (
                  $3 = 'ALL'
                  OR ($3 = 'PENDING_QUEUE' AND m.status IN ('DRAFT','AWAITING_APPROVAL','SCHEDULED','QUEUED','PROCESSING','SUBMITTED_TO_PROVIDER','RETRY_PENDING'))
                  OR ($3 = 'IN_PROGRESS' AND m.status IN ('PROCESSING','SUBMITTED_TO_PROVIDER'))
                  OR ($3 = 'FAILED_OR_DLQ' AND m.status IN ('FAILED','DEAD_LETTER'))
                  OR ($3 = 'DELIVERED_ALL' AND m.status IN ('DELIVERED','READ'))
                  OR (m.status = $3)
              )
              AND ($4 IS NULL OR UPPER(m.recipient_type) = $4)
              AND ($5 IS NULL OR UPPER(m.message_type) = $5)
              AND ($6 IS NULL OR UPPER(m.priority) = $6)
              AND ($7 IS NULL OR UPPER(m.schedule_mode) = $7)
              AND ($8 IS NULL OR UPPER(m.frequency) = $8)
              AND ($9 IS NULL OR m.campus_id = $9)
              AND ($10 IS NULL OR LOWER(COALESCE(m.recipient_class, '')) = LOWER($10))
              AND ($11 IS NULL OR LOWER(COALESCE(m.recipient_section, '')) = LOWER($11))
              AND ($12 IS NULL OR LOWER(COALESCE(m.recipient_department, '')) = LOWER($12))
              AND ($13 IS NULL OR m.created_by = $13)
              AND ($14 IS NULL OR (
                  m.queue_code ILIKE '%%' || $14 || '%%'
                  OR m.message_title ILIKE '%%' || $14 || '%%'
                  OR m.message_body ILIKE '%%' || $14 || '%%'
                  OR m.recipient_name ILIKE '%%' || $14 || '%%'
                  OR COALESCE(m.recipient_contact, '') ILIKE '%%' || $14 || '%%'
              ))
              AND ($15 IS NULL OR m.created_at >= $15)
              AND ($16 IS NULL OR m.created_at <= $16)
            ORDER BY %s
            LIMIT $17 OFFSET $18
        ) sub
    $sql$, v_order_clause)
    INTO v_items
    USING p_school_id, v_ch, v_st, v_rt, v_mt, v_pr, v_sm, v_fr,
          p_campus_id, v_cls, v_sec, v_dept, p_created_by, v_q, p_from_date, p_to_date,
          v_limit, v_offset;

    RETURN jsonb_build_object(
        'success', true,
        'page', GREATEST(1, COALESCE(p_page, 1)),
        'page_size', v_limit,
        'total_items', v_total,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INT),
        'items', v_items
    );
END;
$$;

-- 7. Get full Message Details (with Attempts + Delivery Timeline)
CREATE OR REPLACE FUNCTION public.fn_mq_get_message_detail(
    p_school_id UUID,
    p_queue_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_msg RECORD;
    v_attempts JSONB;
    v_events JSONB;
    v_school_name TEXT;
    v_campus_name TEXT;
    v_creator_name TEXT;
BEGIN
    SELECT m.*, s.name AS school_name, c.name AS campus_name, pr.full_name AS creator_name
    INTO v_msg
    FROM public.communication_message_queue m
    LEFT JOIN public.schools s ON s.id = m.school_id
    LEFT JOIN public.campuses c ON c.id = m.campus_id
    LEFT JOIN public.profiles pr ON pr.id = m.created_by
    WHERE m.id = p_queue_id AND m.school_id = p_school_id;

    IF v_msg.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Message not found in institution queue');
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'attempt_number', a.attempt_number,
        'channel', a.channel,
        'provider', a.provider,
        'sender_identity', a.sender_identity,
        'started_at', a.started_at,
        'completed_at', a.completed_at,
        'attempt_status', a.attempt_status,
        'http_status', a.http_status,
        'failure_category', a.failure_category,
        'failure_code', a.failure_code,
        'failure_message', a.failure_message,
        'provider_message_id', a.provider_message_id,
        'provider_response', a.provider_response,
        'worker_id', a.worker_id
    ) ORDER BY a.attempt_number DESC), '[]'::JSONB)
    INTO v_attempts
    FROM public.communication_message_attempts a
    WHERE a.queue_id = p_queue_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', e.id,
        'event_type', e.event_type,
        'title', e.title,
        'description', e.description,
        'metadata', e.metadata,
        'created_at', e.created_at
    ) ORDER BY e.created_at ASC), '[]'::JSONB)
    INTO v_events
    FROM public.communication_delivery_events e
    WHERE e.queue_id = p_queue_id;

    RETURN jsonb_build_object(
        'success', true,
        'message', jsonb_build_object(
            'id', v_msg.id,
            'queue_code', v_msg.queue_code,
            'school_id', v_msg.school_id,
            'school_name', v_msg.school_name,
            'campus_id', v_msg.campus_id,
            'campus_name', v_msg.campus_name,
            'source_module', v_msg.source_module,
            'source_entity_id', v_msg.source_entity_id,
            'message_type', v_msg.message_type,
            'channel', v_msg.channel,
            'sender_identity', v_msg.sender_identity,
            'recipient_user_id', v_msg.recipient_user_id,
            'recipient_name', v_msg.recipient_name,
            'recipient_type', v_msg.recipient_type,
            'recipient_contact_masked', public.fn_comm_mask_contact(v_msg.recipient_contact, v_msg.channel),
            'recipient_class', v_msg.recipient_class,
            'recipient_section', v_msg.recipient_section,
            'recipient_department', v_msg.recipient_department,
            'message_title', v_msg.message_title,
            'email_subject', v_msg.email_subject,
            'message_body', v_msg.message_body,
            'html_body', v_msg.html_body,
            'attachments', v_msg.attachments,
            'dynamic_variables', v_msg.dynamic_variables,
            'metadata', v_msg.metadata,
            'schedule_mode', v_msg.schedule_mode,
            'scheduled_at', v_msg.scheduled_at,
            'next_attempt_at', v_msg.next_attempt_at,
            'frequency', v_msg.frequency
        ) || jsonb_build_object(
            'priority', v_msg.priority,
            'status', v_msg.status,
            'suppression_reason', v_msg.suppression_reason,
            'attempt_count', v_msg.attempt_count,
            'max_attempts', v_msg.max_attempts,
            'retry_delay_seconds', v_msg.retry_delay_seconds,
            'provider_name', v_msg.provider_name,
            'provider_message_id', v_msg.provider_message_id,
            'provider_response', v_msg.provider_response,
            'failure_category', v_msg.failure_category,
            'failure_reason', v_msg.failure_reason,
            'estimated_cost', v_msg.estimated_cost,
            'actual_cost', v_msg.actual_cost,
            'created_by', v_msg.created_by,
            'created_by_name', v_msg.creator_name,
            'created_at', v_msg.created_at,
            'approved_at', v_msg.approved_at,
            'processing_started_at', v_msg.processing_started_at,
            'submitted_at', v_msg.submitted_at,
            'delivered_at', v_msg.delivered_at,
            'read_at', v_msg.read_at,
            'failed_at', v_msg.failed_at,
            'cancelled_at', v_msg.cancelled_at,
            'expired_at', v_msg.expired_at,
            'last_attempt_at', v_msg.last_attempt_at
        ),
        'attempts', v_attempts,
        'timeline', v_events
    );
END;
$$;

-- 8. Resolve Target Audience Recipients dynamically from existing profiles (no profile duplication)
CREATE OR REPLACE FUNCTION public.fn_mq_resolve_recipients(
    p_school_id UUID,
    p_audience_type TEXT,
    p_channel TEXT DEFAULT 'EMAIL',
    p_user_ids UUID[] DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_campus_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_limit INT DEFAULT 500
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_at TEXT := UPPER(TRIM(COALESCE(p_audience_type, 'STUDENT')));
    v_ch TEXT := UPPER(TRIM(COALESCE(p_channel, 'EMAIL')));
    v_items JSONB;
    v_total INT := 0;
BEGIN
    WITH matched AS (
        SELECT DISTINCT ON (p.id)
            p.id AS user_id,
            p.full_name,
            UPPER(COALESCE(p.role, 'USER')) AS recipient_type,
            p.class AS class_name,
            COALESCE(sec.name, '') AS section_name,
            p.department,
            p.admission_number,
            p.email,
            COALESCE(NULLIF(p.phone, ''), NULLIF(p.father_phone, ''), NULLIF(p.mother_phone, ''), NULLIF(p.guardian_phone, '')) AS phone_number,
            COALESCE(NULLIF(p.father_name, ''), NULLIF(p.mother_name, ''), NULLIF(p.local_guardian, ''), p.full_name) AS parent_name,
            COALESCE(p.email_notifications, TRUE) AS email_opt_in,
            COALESCE(p.sms_alerts, TRUE) AS sms_opt_in,
            COALESCE(p.push_notifications, TRUE) AS push_opt_in,
            w.full_name AS ward_name,
            w.class AS ward_class,
            w.admission_number AS ward_admission_number
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        LEFT JOIN public.profiles w ON w.id = p.ward_student_id
        WHERE p.school_id = p_school_id
          AND UPPER(COALESCE(p.status, 'ACTIVE')) = 'ACTIVE'
          AND (
              (p_user_ids IS NOT NULL AND array_length(p_user_ids, 1) > 0 AND p.id = ANY(p_user_ids))
              OR (
                  (p_user_ids IS NULL OR array_length(p_user_ids, 1) IS NULL)
                  AND (
                      v_at = 'INSTITUTION'
                      OR (v_at = 'STUDENT' AND LOWER(p.role) = 'student')
                      OR (v_at = 'PARENT' AND LOWER(p.role) = 'parent')
                      OR (v_at = 'TEACHER' AND LOWER(p.role) = 'teacher')
                      OR (v_at = 'STAFF' AND LOWER(p.role) NOT IN ('student', 'parent', 'teacher'))
                      OR (v_at = 'ALL_STAFF' AND LOWER(p.role) NOT IN ('student', 'parent'))
                      OR (v_at = 'CLASS' AND LOWER(p.role) = 'student' AND (p_class_name IS NULL OR p_class_name = '' OR LOWER(COALESCE(p.class, '')) = LOWER(p_class_name)))
                      OR (v_at = 'SECTION' AND LOWER(p.role) = 'student' AND (p_class_name IS NULL OR p_class_name = '' OR LOWER(COALESCE(p.class, '')) = LOWER(p_class_name)) AND (p_section_name IS NULL OR p_section_name = '' OR LOWER(COALESCE(sec.name, '')) = LOWER(p_section_name)))
                      OR (v_at = 'DEPARTMENT' AND (p_department IS NULL OR p_department = '' OR LOWER(COALESCE(p.department, '')) = LOWER(p_department)))
                      OR (v_at IN ('CAMPUS', 'CUSTOM_GROUP'))
                  )
              )
          )
          AND (p_search IS NULL OR p_search = '' OR p.full_name ILIKE '%' || p_search || '%' OR COALESCE(p.email, '') ILIKE '%' || p_search || '%' OR COALESCE(p.phone, '') ILIKE '%' || p_search || '%' OR COALESCE(p.admission_number, '') ILIKE '%' || p_search || '%')
        ORDER BY p.id, p.full_name ASC
    )
    SELECT
        (SELECT COUNT(*) FROM matched),
        COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'user_id', m.user_id,
                'full_name', m.full_name,
                'recipient_type', m.recipient_type,
                'class_name', COALESCE(m.class_name, m.ward_class, ''),
                'section_name', m.section_name,
                'department', COALESCE(m.department, ''),
                'admission_number', COALESCE(m.admission_number, m.ward_admission_number, ''),
                'parent_name', m.parent_name,
                'email', m.email,
                'phone', m.phone_number,
                'masked_contact', public.fn_comm_mask_contact(
                    CASE WHEN v_ch = 'EMAIL' THEN m.email ELSE m.phone_number END,
                    v_ch
                ),
                'opt_in', CASE
                    WHEN v_ch = 'EMAIL' THEN m.email_opt_in
                    WHEN v_ch IN ('SMS', 'WHATSAPP') THEN m.sms_opt_in
                    WHEN v_ch = 'PUSH' THEN m.push_opt_in
                    ELSE TRUE
                END
            ) ORDER BY m.full_name ASC)
            FROM (SELECT * FROM matched LIMIT LEAST(2000, GREATEST(1, COALESCE(p_limit, 500)))) m
        ), '[]'::JSONB)
    INTO v_total, v_items;

    RETURN jsonb_build_object(
        'success', true,
        'total_count', v_total,
        'recipients', v_items
    );
END;
$$;

-- 9. Helper: Dynamic Variable Substitution & Validation
CREATE OR REPLACE FUNCTION public.fn_comm_render_variables(
    p_template TEXT,
    p_vars JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_out TEXT := COALESCE(p_template, '');
    v_key TEXT;
    v_val TEXT;
    v_unresolved TEXT[];
BEGIN
    IF p_vars IS NOT NULL THEN
        FOR v_key, v_val IN SELECT key, value::TEXT FROM jsonb_each_text(p_vars)
        LOOP
            v_out := replace(v_out, '{{' || v_key || '}}', COALESCE(v_val, ''));
        END LOOP;
    END IF;

    SELECT ARRAY(
        SELECT DISTINCT m[1]
        FROM regexp_matches(v_out, '\{\{([a-zA-Z0-9_]+)\}\}', 'g') AS m
    ) INTO v_unresolved;

    RETURN jsonb_build_object(
        'rendered', v_out,
        'unresolved', COALESCE(to_jsonb(v_unresolved), '[]'::JSONB),
        'valid', (v_unresolved IS NULL OR array_length(v_unresolved, 1) IS NULL)
    );
END;
$$;

-- 10. Enqueue Messages (Supports single, bulk, direct recipients, dynamic variables,
--     opt-out suppression, sender config resolution, and idempotency)
CREATE OR REPLACE FUNCTION public.fn_mq_enqueue_messages(
    p_school_id UUID,
    p_created_by UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_channel TEXT := UPPER(TRIM(COALESCE(p_payload->>'channel', 'EMAIL')));
    v_msg_type TEXT := UPPER(TRIM(COALESCE(p_payload->>'message_type', 'GENERAL_BROADCAST')));
    v_title TEXT := COALESCE(NULLIF(TRIM(p_payload->>'message_title'), ''), 'Notification');
    v_subject TEXT := COALESCE(NULLIF(TRIM(p_payload->>'email_subject'), ''), v_title);
    v_body TEXT := COALESCE(p_payload->>'message_body', '');
    v_html_body TEXT := NULLIF(p_payload->>'html_body', '');
    v_priority TEXT := UPPER(TRIM(COALESCE(p_payload->>'priority', 'NORMAL')));
    v_schedule_mode TEXT := UPPER(TRIM(COALESCE(p_payload->>'schedule_mode', 'INSTANT')));
    v_frequency TEXT := UPPER(TRIM(COALESCE(p_payload->>'frequency', 'ONE_TIME')));
    v_status_req TEXT := UPPER(TRIM(COALESCE(p_payload->>'status', '')));
    v_scheduled_at TIMESTAMPTZ := COALESCE(NULLIF(p_payload->>'scheduled_at', '')::TIMESTAMPTZ, NOW());
    v_source_module TEXT := UPPER(TRIM(COALESCE(p_payload->>'source_module', 'ANNOUNCEMENTS')));
    v_source_entity_id UUID := NULLIF(p_payload->>'source_entity_id', '')::UUID;
    v_campus_id UUID := NULLIF(p_payload->>'campus_id', '')::UUID;
    v_template_id UUID := NULLIF(p_payload->>'template_id', '')::UUID;
    v_schedule_id UUID := NULLIF(p_payload->>'schedule_id', '')::UUID;
    v_attachments JSONB := COALESCE(p_payload->'attachments', '[]'::JSONB);
    v_extra_vars JSONB := COALESCE(p_payload->'dynamic_variables', '{}'::JSONB);
    v_metadata JSONB := COALESCE(p_payload->'metadata', '{}'::JSONB);
    v_deep_link TEXT := NULLIF(p_payload->>'deep_link', '');
    v_school_name TEXT;
    v_chan_cfg JSONB;
    v_rule RECORD;
    v_sender TEXT;
    v_provider TEXT;
    v_cost_per_unit NUMERIC(10,4) := 0;
    v_max_retries INT := 3;
    v_retry_delay INT := 60;
    v_batch_id UUID;
    v_batch_code TEXT;
    v_recipients JSONB := COALESCE(p_payload->'recipients', '[]'::JSONB);
    v_rec JSONB;
    v_total INT := 0;
    v_queued INT := 0;
    v_suppressed INT := 0;
    v_duplicates INT := 0;
    v_created_ids UUID[] := ARRAY[]::UUID[];
    v_qid UUID;
    v_qcode TEXT;
    v_user_id UUID;
    v_rec_name TEXT;
    v_rec_type TEXT;
    v_contact TEXT;
    v_opt_in BOOLEAN;
    v_suppression TEXT;
    v_final_status TEXT;
    v_vars JSONB;
    v_ren_title JSONB;
    v_ren_subj JSONB;
    v_ren_body JSONB;
    v_ren_html JSONB;
    v_idem_key TEXT;
    v_prof RECORD;
BEGIN
    IF TRIM(v_body) = '' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Message body cannot be empty');
    END IF;

    SELECT name INTO v_school_name FROM public.schools WHERE id = p_school_id;
    v_chan_cfg := public.fn_mq_resolve_channel_config(p_school_id, v_channel);
    v_provider := COALESCE(v_chan_cfg->>'provider_name', v_channel);
    v_cost_per_unit := COALESCE((v_chan_cfg->>'cost_per_unit')::NUMERIC, 0);

    SELECT * INTO v_rule
    FROM public.communication_delivery_rules
    WHERE school_id = p_school_id
      AND message_type IN (v_msg_type, 'DEFAULT')
      AND channel IN (v_channel, 'ALL')
      AND is_active = TRUE
    ORDER BY (message_type = v_msg_type) DESC, (channel = v_channel) DESC
    LIMIT 1;

    IF v_rule.id IS NOT NULL THEN
        v_max_retries := COALESCE(v_rule.max_retries, 3);
        v_retry_delay := COALESCE(v_rule.retry_delay_seconds, 60);
        v_sender := COALESCE(NULLIF(p_payload->>'sender_identity', ''), NULLIF(v_rule.sender_override, ''), NULLIF(v_chan_cfg->>'sender_identity', ''));
        IF v_status_req = '' AND v_schedule_mode = 'INSTANT' AND v_rule.delivery_mode = 'SCHEDULED' AND NULLIF(p_payload->>'scheduled_at', '') IS NULL THEN
            v_schedule_mode := 'SCHEDULED';
        END IF;
    ELSE
        v_sender := COALESCE(NULLIF(p_payload->>'sender_identity', ''), NULLIF(v_chan_cfg->>'sender_identity', ''));
    END IF;

    -- Resolve recipients from audience_filter if explicit recipients array is empty
    IF jsonb_array_length(v_recipients) = 0 AND p_payload ? 'audience_type' THEN
        SELECT (public.fn_mq_resolve_recipients(
            p_school_id,
            p_payload->>'audience_type',
            v_channel,
            CASE WHEN p_payload ? 'target_user_ids' THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'target_user_ids'))::UUID[] ELSE NULL END,
            p_payload->>'target_class',
            p_payload->>'target_section',
            p_payload->>'target_department',
            v_campus_id,
            NULL,
            2000
        ))->'recipients' INTO v_recipients;
    END IF;

    v_total := jsonb_array_length(v_recipients);
    IF v_total = 0 THEN
        RETURN jsonb_build_object('success', false, 'error', 'No target recipients resolved for message');
    END IF;

    -- Create batch header
    v_batch_code := 'BATCH-' || LPAD(nextval('public.seq_comm_batch_code')::TEXT, 5, '0');
    INSERT INTO public.communication_queue_batches (
        batch_code, school_id, campus_id, message_type, channel, title,
        audience_type, audience_summary, total_recipients, created_by
    ) VALUES (
        v_batch_code, p_school_id, v_campus_id, v_msg_type, v_channel, v_title,
        COALESCE(p_payload->>'audience_type', 'CUSTOM'),
        COALESCE(p_payload->>'audience_summary', v_total || ' recipient(s)'),
        v_total, p_created_by
    ) RETURNING id INTO v_batch_id;

    FOR v_rec IN SELECT * FROM jsonb_array_elements(v_recipients)
    LOOP
        v_user_id := NULLIF(v_rec->>'user_id', '')::UUID;
        v_rec_name := COALESCE(NULLIF(v_rec->>'full_name', ''), NULLIF(v_rec->>'recipient_name', ''), 'Recipient');
        v_rec_type := UPPER(COALESCE(NULLIF(v_rec->>'recipient_type', ''), 'USER'));
        v_opt_in := COALESCE((v_rec->>'opt_in')::BOOLEAN, TRUE);
        v_suppression := NULL;

        IF v_user_id IS NOT NULL THEN
            SELECT p.*, w.full_name AS ward_name
            INTO v_prof
            FROM public.profiles p
            LEFT JOIN public.profiles w ON w.id = p.ward_student_id
            WHERE p.id = v_user_id AND p.school_id = p_school_id;

            IF v_prof.id IS NOT NULL THEN
                v_rec_name := COALESCE(NULLIF(v_rec_name, 'Recipient'), v_prof.full_name);
                IF v_channel = 'EMAIL' THEN
                    v_contact := COALESCE(NULLIF(v_rec->>'recipient_contact', ''), NULLIF(v_rec->>'email', ''), NULLIF(v_prof.email, ''), NULLIF(v_prof.guardian_email, ''));
                    v_opt_in := v_opt_in AND COALESCE(v_prof.email_notifications, TRUE);
                ELSIF v_channel IN ('SMS', 'WHATSAPP') THEN
                    v_contact := public.fn_comm_normalize_phone(COALESCE(NULLIF(v_rec->>'recipient_contact', ''), NULLIF(v_rec->>'phone', ''), NULLIF(v_prof.phone, ''), NULLIF(v_prof.father_phone, ''), NULLIF(v_prof.mother_phone, ''), NULLIF(v_prof.guardian_phone, '')));
                    v_opt_in := v_opt_in AND COALESCE(v_prof.sms_alerts, TRUE);
                ELSIF v_channel = 'PUSH' THEN
                    v_contact := COALESCE(NULLIF(v_rec->>'recipient_contact', ''), v_prof.id::TEXT);
                    v_opt_in := v_opt_in AND COALESCE(v_prof.push_notifications, TRUE);
                ELSE
                    v_contact := COALESCE(NULLIF(v_rec->>'recipient_contact', ''), v_prof.id::TEXT);
                END IF;
            END IF;
        ELSE
            IF v_channel = 'EMAIL' THEN
                v_contact := NULLIF(TRIM(COALESCE(v_rec->>'recipient_contact', v_rec->>'email', '')), '');
            ELSIF v_channel IN ('SMS', 'WHATSAPP') THEN
                v_contact := public.fn_comm_normalize_phone(COALESCE(v_rec->>'recipient_contact', v_rec->>'phone', ''));
            ELSE
                v_contact := COALESCE(NULLIF(v_rec->>'recipient_contact', ''), v_rec_name);
            END IF;
        END IF;

        -- Build merged dynamic variables
        v_vars := jsonb_build_object(
            'institution_name', COALESCE(v_school_name, 'EduSHAMIIT'),
            'student_name', COALESCE(v_rec->>'student_name', v_rec_name),
            'parent_name', COALESCE(v_rec->>'parent_name', v_rec_name),
            'teacher_name', COALESCE(v_rec->>'teacher_name', v_rec_name),
            'class_name', COALESCE(v_rec->>'class_name', ''),
            'section_name', COALESCE(v_rec->>'section_name', ''),
            'admission_number', COALESCE(v_rec->>'admission_number', ''),
            'academic_year', COALESCE(v_rec->>'academic_year', '2026-2027')
        ) || v_extra_vars || COALESCE(v_rec->'variables', '{}'::JSONB);

        v_ren_title := public.fn_comm_render_variables(v_title, v_vars);
        v_ren_subj := public.fn_comm_render_variables(v_subject, v_vars);
        v_ren_body := public.fn_comm_render_variables(v_body, v_vars);
        v_ren_html := CASE WHEN v_html_body IS NOT NULL THEN public.fn_comm_render_variables(v_html_body, v_vars) ELSE jsonb_build_object('rendered', NULL, 'valid', TRUE, 'unresolved', '[]'::JSONB) END;

        IF NOT (v_ren_body->>'valid')::BOOLEAN THEN
            RETURN jsonb_build_object(
                'success', false,
                'error', 'Unresolved dynamic variables: ' || (v_ren_body->'unresolved')::TEXT
            );
        END IF;

        -- Validate contact & opt-in safeguards
        IF NOT v_opt_in THEN
            v_suppression := 'Recipient opted out of ' || v_channel || ' notifications';
        ELSIF v_channel = 'EMAIL' AND (v_contact IS NULL OR v_contact !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') THEN
            v_suppression := 'Missing or invalid email address';
        ELSIF v_channel IN ('SMS', 'WHATSAPP') AND (v_contact IS NULL OR v_contact !~ '^(\+?[1-9]\d{6,14})$') THEN
            v_suppression := 'Missing or invalid mobile phone number';
        END IF;

        IF v_suppression IS NOT NULL THEN
            v_final_status := 'SUPPRESSED';
        ELSIF v_status_req IN ('DRAFT', 'AWAITING_APPROVAL') THEN
            v_final_status := v_status_req;
        ELSIF v_schedule_mode IN ('SCHEDULED', 'RECURRING') OR v_scheduled_at > NOW() + INTERVAL '5 seconds' THEN
            v_final_status := 'SCHEDULED';
        ELSE
            v_final_status := 'QUEUED';
        END IF;

        v_idem_key := NULLIF(TRIM(COALESCE(v_rec->>'idempotency_key', '')), '');
        IF v_idem_key IS NULL AND NULLIF(TRIM(COALESCE(p_payload->>'idempotency_prefix', '')), '') IS NOT NULL THEN
            v_idem_key := (p_payload->>'idempotency_prefix') || ':' || v_channel || ':' || COALESCE(v_user_id::TEXT, v_contact, v_rec_name);
        END IF;

        BEGIN
            INSERT INTO public.communication_message_queue (
                school_id, campus_id, batch_id, schedule_id, source_module, source_entity_id,
                message_type, channel, sender_identity,
                recipient_user_id, recipient_name, recipient_type, recipient_contact,
                recipient_class, recipient_section, recipient_department,
                message_title, email_subject, message_body, html_body,
                template_id, dynamic_variables, attachments, deep_link, metadata,
                schedule_mode, scheduled_at, next_attempt_at, frequency, priority, status,
                suppression_reason, max_attempts, retry_delay_seconds, idempotency_key,
                provider_name, estimated_cost, created_by
            ) VALUES (
                p_school_id, v_campus_id, v_batch_id, v_schedule_id, v_source_module, v_source_entity_id,
                v_msg_type, v_channel, v_sender,
                v_user_id, v_rec_name, v_rec_type, v_contact,
                NULLIF(v_rec->>'class_name', ''), NULLIF(v_rec->>'section_name', ''), NULLIF(v_rec->>'department', ''),
                v_ren_title->>'rendered', v_ren_subj->>'rendered', v_ren_body->>'rendered', v_ren_html->>'rendered',
                v_template_id, v_vars, v_attachments, v_deep_link, v_metadata,
                v_schedule_mode, v_scheduled_at, v_scheduled_at, v_frequency, v_priority, v_final_status,
                v_suppression, v_max_retries, v_retry_delay, v_idem_key,
                v_provider, v_cost_per_unit, p_created_by
            )
            RETURNING id, queue_code INTO v_qid, v_qcode;

            v_created_ids := array_append(v_created_ids, v_qid);
            IF v_final_status = 'SUPPRESSED' THEN
                v_suppressed := v_suppressed + 1;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (v_qid, p_school_id, 'SUPPRESSED', 'Message Suppressed', v_suppression, p_created_by);
            ELSE
                v_queued := v_queued + 1;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (
                    v_qid, p_school_id, v_final_status,
                    CASE v_final_status
                        WHEN 'DRAFT' THEN 'Saved as Draft'
                        WHEN 'AWAITING_APPROVAL' THEN 'Submitted for Approval'
                        WHEN 'SCHEDULED' THEN 'Scheduled for Delivery'
                        ELSE 'Added to Message Queue'
                    END,
                    'Channel: ' || v_channel || ' | Type: ' || v_msg_type || ' | Sender: ' || COALESCE(v_sender, 'System Default'),
                    p_created_by
                );
            END IF;
        EXCEPTION WHEN unique_violation THEN
            v_duplicates := v_duplicates + 1;
        END;
    END LOOP;

    UPDATE public.communication_queue_batches
    SET queued_count = v_queued, suppressed_count = v_suppressed
    WHERE id = v_batch_id;

    RETURN jsonb_build_object(
        'success', true,
        'batch_id', v_batch_id,
        'batch_code', v_batch_code,
        'total_recipients', v_total,
        'queued_count', v_queued,
        'suppressed_count', v_suppressed,
        'duplicate_skipped', v_duplicates,
        'queue_ids', to_jsonb(v_created_ids)
    );
END;
$$;

-- 11. Atomic Rate-Limit Window Reservation (Concurrency-Safe across workers)
CREATE OR REPLACE FUNCTION public.fn_mq_try_reserve_rate_slot(
    p_school_id UUID,
    p_channel TEXT,
    p_message_type TEXT,
    p_max_count INT,
    p_interval TEXT,
    p_daily_quota INT DEFAULT 5000,
    p_monthly_quota INT DEFAULT 100000,
    p_daily_budget NUMERIC DEFAULT 100000,
    p_monthly_budget NUMERIC DEFAULT 1000000,
    p_unit_cost NUMERIC DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_win_key TEXT;
    v_day_key TEXT := 'DAY:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD');
    v_mon_key TEXT := 'MON:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM');
    v_cur_cnt INT;
    v_day_cnt INT;
    v_mon_cnt INT;
    v_day_spend NUMERIC;
    v_mon_spend NUMERIC;
    v_mt TEXT := COALESCE(NULLIF(p_message_type, ''), 'DEFAULT');
BEGIN
    v_win_key := CASE UPPER(COALESCE(p_interval, 'MINUTE'))
        WHEN 'SECOND' THEN 'SEC:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS')
        WHEN 'MINUTE' THEN 'MIN:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI')
        WHEN 'HOUR'   THEN 'HR:'  || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24')
        WHEN 'DAY'    THEN 'DAY:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD')
        WHEN 'WEEK'   THEN 'WK:'  || to_char(v_now AT TIME ZONE 'UTC', 'IYYY-IW')
        WHEN 'MONTH'  THEN 'MON:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM')
        ELSE 'MIN:' || to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI')
    END;

    -- Check daily & monthly cost budgets from actual queued/dispatched totals
    IF p_unit_cost > 0 THEN
        SELECT
            COALESCE(SUM(COALESCE(actual_cost, estimated_cost)) FILTER (WHERE created_at >= date_trunc('day', v_now)), 0),
            COALESCE(SUM(COALESCE(actual_cost, estimated_cost)) FILTER (WHERE created_at >= date_trunc('month', v_now)), 0)
        INTO v_day_spend, v_mon_spend
        FROM public.communication_message_queue
        WHERE school_id = p_school_id AND channel = p_channel AND status IN ('PROCESSING', 'SUBMITTED_TO_PROVIDER', 'DELIVERED', 'READ');

        IF p_daily_budget > 0 AND (v_day_spend + p_unit_cost) > p_daily_budget THEN
            RETURN jsonb_build_object('allowed', false, 'reason', 'DAILY_BUDGET_REACHED');
        END IF;
        IF p_monthly_budget > 0 AND (v_mon_spend + p_unit_cost) > p_monthly_budget THEN
            RETURN jsonb_build_object('allowed', false, 'reason', 'MONTHLY_BUDGET_REACHED');
        END IF;
    END IF;

    -- Atomically increment and check rate window
    INSERT INTO public.communication_rate_limit_windows (school_id, channel, message_type, window_key, dispatched_count)
    VALUES (p_school_id, p_channel, v_mt, v_win_key, 1)
    ON CONFLICT (school_id, channel, message_type, window_key) DO UPDATE
        SET dispatched_count = public.communication_rate_limit_windows.dispatched_count + 1,
            updated_at = NOW()
        WHERE public.communication_rate_limit_windows.dispatched_count < GREATEST(1, p_max_count)
    RETURNING dispatched_count INTO v_cur_cnt;

    IF v_cur_cnt IS NULL THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'RATE_LIMIT_EXCEEDED', 'window_key', v_win_key);
    END IF;

    -- Daily quota check
    IF p_daily_quota > 0 AND v_win_key <> v_day_key THEN
        INSERT INTO public.communication_rate_limit_windows (school_id, channel, message_type, window_key, dispatched_count)
        VALUES (p_school_id, p_channel, 'QUOTA_ALL', v_day_key, 1)
        ON CONFLICT (school_id, channel, message_type, window_key) DO UPDATE
            SET dispatched_count = public.communication_rate_limit_windows.dispatched_count + 1,
                updated_at = NOW()
            WHERE public.communication_rate_limit_windows.dispatched_count < p_daily_quota
        RETURNING dispatched_count INTO v_day_cnt;

        IF v_day_cnt IS NULL THEN
            RETURN jsonb_build_object('allowed', false, 'reason', 'DAILY_QUOTA_REACHED');
        END IF;
    END IF;

    -- Monthly quota check
    IF p_monthly_quota > 0 AND v_win_key <> v_mon_key THEN
        INSERT INTO public.communication_rate_limit_windows (school_id, channel, message_type, window_key, dispatched_count)
        VALUES (p_school_id, p_channel, 'QUOTA_ALL', v_mon_key, 1)
        ON CONFLICT (school_id, channel, message_type, window_key) DO UPDATE
            SET dispatched_count = public.communication_rate_limit_windows.dispatched_count + 1,
                updated_at = NOW()
            WHERE public.communication_rate_limit_windows.dispatched_count < p_monthly_quota
        RETURNING dispatched_count INTO v_mon_cnt;

        IF v_mon_cnt IS NULL THEN
            RETURN jsonb_build_object('allowed', false, 'reason', 'MONTHLY_QUOTA_REACHED');
        END IF;
    END IF;

    RETURN jsonb_build_object('allowed', true, 'window_key', v_win_key, 'slot_count', v_cur_cnt);
END;
$$;

-- 12. Atomic Worker Claim Due Jobs (FOR UPDATE SKIP LOCKED + Stuck-Job Recovery + Throttling + Quiet Hours)
CREATE OR REPLACE FUNCTION public.fn_mq_claim_due_jobs(
    p_worker_id TEXT,
    p_batch_size INT DEFAULT 20,
    p_lease_seconds INT DEFAULT 120
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_claimed JSONB := '[]'::JSONB;
    v_rec RECORD;
    v_rule RECORD;
    v_chan JSONB;
    v_slot JSONB;
    v_rate_count INT;
    v_rate_interval TEXT;
    v_daily_quota INT;
    v_monthly_quota INT;
    v_daily_budget NUMERIC;
    v_monthly_budget NUMERIC;
    v_local_hhmm TEXT;
    v_tz TEXT;
    v_in_quiet BOOLEAN;
    v_claimed_count INT := 0;
BEGIN
    -- Recover stuck jobs whose worker lock expired
    UPDATE public.communication_message_queue
    SET status = CASE WHEN attempt_count < max_attempts THEN 'RETRY_PENDING' ELSE 'DEAD_LETTER' END,
        next_attempt_at = NOW() + INTERVAL '15 seconds',
        failure_category = 'WORKER_TIMEOUT',
        failure_reason = 'Worker lease expired before completion; recovered for retry',
        worker_id = NULL,
        locked_until = NULL,
        updated_at = NOW()
    WHERE status = 'PROCESSING'
      AND locked_until IS NOT NULL
      AND locked_until < NOW();

    -- Promote due SCHEDULED messages to QUEUED
    UPDATE public.communication_message_queue
    SET status = 'QUEUED',
        updated_at = NOW()
    WHERE status = 'SCHEDULED'
      AND scheduled_at <= NOW();

    FOR v_rec IN
        SELECT m.*
        FROM public.communication_message_queue m
        WHERE m.status IN ('QUEUED', 'RETRY_PENDING')
          AND m.next_attempt_at <= NOW()
        ORDER BY
            CASE m.priority WHEN 'CRITICAL' THEN 1 WHEN 'HIGH' THEN 2 WHEN 'NORMAL' THEN 3 ELSE 4 END,
            m.scheduled_at ASC,
            m.created_at ASC
        LIMIT LEAST(100, GREATEST(1, COALESCE(p_batch_size, 20))) * 2
        FOR UPDATE OF m SKIP LOCKED
    LOOP
        EXIT WHEN v_claimed_count >= LEAST(100, GREATEST(1, COALESCE(p_batch_size, 20)));

        -- Load matching delivery rule (specific message_type+channel -> message_type+ALL -> DEFAULT)
        SELECT * INTO v_rule
        FROM public.communication_delivery_rules
        WHERE school_id = v_rec.school_id
          AND message_type IN (v_rec.message_type, 'DEFAULT')
          AND channel IN (v_rec.channel, 'ALL')
          AND is_active = TRUE
        ORDER BY (message_type = v_rec.message_type) DESC, (channel = v_rec.channel) DESC
        LIMIT 1;

        IF v_rule.id IS NOT NULL AND NOT v_rule.enable_queue_processing THEN
            CONTINUE;
        END IF;

        -- Quiet Hours Check (CRITICAL messages bypass quiet hours)
        IF v_rule.id IS NOT NULL AND v_rule.enable_quiet_hours AND v_rec.priority <> 'CRITICAL' THEN
            v_tz := COALESCE(NULLIF(v_rule.institution_timezone, ''), 'Asia/Kolkata');
            v_local_hhmm := to_char(NOW() AT TIME ZONE v_tz, 'HH24:MI');
            IF v_rule.quiet_hours_start <= v_rule.quiet_hours_end THEN
                v_in_quiet := (v_local_hhmm >= v_rule.quiet_hours_start AND v_local_hhmm < v_rule.quiet_hours_end);
            ELSE
                v_in_quiet := (v_local_hhmm >= v_rule.quiet_hours_start OR v_local_hhmm < v_rule.quiet_hours_end);
            END IF;
            IF v_in_quiet THEN
                CONTINUE;
            END IF;
        END IF;

        v_chan := public.fn_mq_resolve_channel_config(v_rec.school_id, v_rec.channel);
        IF NOT COALESCE((v_chan->>'is_enabled')::BOOLEAN, TRUE) THEN
            CONTINUE;
        END IF;

        v_rate_count := COALESCE(v_rule.send_rate, (v_chan->>'rate_limit_count')::INT, 60);
        v_rate_interval := COALESCE(v_rule.rate_interval, v_chan->>'rate_limit_interval', 'MINUTE');
        v_daily_quota := COALESCE(v_rule.daily_quota, (v_chan->>'daily_quota')::INT, 5000);
        v_monthly_quota := COALESCE(v_rule.monthly_quota, (v_chan->>'monthly_quota')::INT, 100000);
        v_daily_budget := COALESCE(v_rule.daily_budget, (v_chan->>'daily_budget')::NUMERIC, 100000);
        v_monthly_budget := COALESCE(v_rule.monthly_budget, (v_chan->>'monthly_budget')::NUMERIC, 1000000);

        v_slot := public.fn_mq_try_reserve_rate_slot(
            v_rec.school_id, v_rec.channel, v_rec.message_type,
            v_rate_count, v_rate_interval, v_daily_quota, v_monthly_quota,
            v_daily_budget, v_monthly_budget, COALESCE(v_rec.estimated_cost, 0)
        );

        IF NOT COALESCE((v_slot->>'allowed')::BOOLEAN, FALSE) THEN
            CONTINUE;
        END IF;

        UPDATE public.communication_message_queue
        SET status = 'PROCESSING',
            worker_id = p_worker_id,
            locked_until = NOW() + (GREATEST(30, COALESCE(p_lease_seconds, 120)) || ' seconds')::INTERVAL,
            processing_started_at = COALESCE(processing_started_at, NOW()),
            attempt_count = attempt_count + 1,
            last_attempt_at = NOW(),
            sender_identity = COALESCE(NULLIF(sender_identity, ''), NULLIF(v_chan->>'sender_identity', '')),
            updated_at = NOW()
        WHERE id = v_rec.id;

        INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description)
        VALUES (v_rec.id, v_rec.school_id, 'WORKER_CLAIMED', 'Claimed by Worker', 'Worker ' || p_worker_id || ' (Attempt #' || (v_rec.attempt_count + 1) || ')');

        v_claimed := v_claimed || jsonb_build_object(
            'id', v_rec.id,
            'queue_code', v_rec.queue_code,
            'school_id', v_rec.school_id,
            'message_type', v_rec.message_type,
            'channel', v_rec.channel,
            'sender_identity', COALESCE(NULLIF(v_rec.sender_identity, ''), v_chan->>'sender_identity'),
            'recipient_user_id', v_rec.recipient_user_id,
            'recipient_name', v_rec.recipient_name,
            'recipient_type', v_rec.recipient_type,
            'recipient_contact', v_rec.recipient_contact,
            'message_title', v_rec.message_title,
            'email_subject', v_rec.email_subject,
            'message_body', v_rec.message_body,
            'html_body', v_rec.html_body,
            'attachments', v_rec.attachments,
            'deep_link', v_rec.deep_link,
            'metadata', v_rec.metadata,
            'priority', v_rec.priority,
            'attempt_number', v_rec.attempt_count + 1,
            'max_attempts', v_rec.max_attempts,
            'retry_delay_seconds', v_rec.retry_delay_seconds,
            'source_module', v_rec.source_module,
            'source_entity_id', v_rec.source_entity_id,
            'channel_config', v_chan
        );
        v_claimed_count := v_claimed_count + 1;
    END LOOP;

    RETURN jsonb_build_object('success', true, 'count', v_claimed_count, 'jobs', v_claimed);
END;
$$;

-- 13. Record Delivery Attempt Result & Transition Queue Status (Retry / Dead Letter / Submitted / Delivered)
CREATE OR REPLACE FUNCTION public.fn_mq_record_attempt_result(
    p_queue_id UUID,
    p_worker_id TEXT,
    p_attempt_number INT,
    p_result_status TEXT, -- SUBMITTED_TO_PROVIDER, DELIVERED, READ, FAILED
    p_provider_name TEXT DEFAULT NULL,
    p_provider_message_id TEXT DEFAULT NULL,
    p_provider_response JSONB DEFAULT '{}'::JSONB,
    p_http_status INT DEFAULT NULL,
    p_failure_category TEXT DEFAULT NULL,
    p_failure_code TEXT DEFAULT NULL,
    p_failure_message TEXT DEFAULT NULL,
    p_actual_cost NUMERIC DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_msg RECORD;
    v_st TEXT := UPPER(TRIM(p_result_status));
    v_fc TEXT := UPPER(TRIM(COALESCE(p_failure_category, 'UNKNOWN_ERROR')));
    v_is_permanent BOOLEAN;
    v_next_status TEXT;
    v_backoff_sec INT;
    v_next_retry TIMESTAMPTZ;
BEGIN
    SELECT * INTO v_msg FROM public.communication_message_queue WHERE id = p_queue_id FOR UPDATE;
    IF v_msg.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Queue item not found');
    END IF;

    v_is_permanent := v_fc IN ('INVALID_RECIPIENT', 'INVALID_TEMPLATE', 'AUTHENTICATION_FAILURE', 'PERMANENT_PROVIDER_REJECTION');

    IF v_st = 'DELIVERED' THEN
        v_next_status := 'DELIVERED';
    ELSIF v_st = 'READ' THEN
        v_next_status := 'READ';
    ELSIF v_st = 'SUBMITTED_TO_PROVIDER' THEN
        v_next_status := 'SUBMITTED_TO_PROVIDER';
    ELSE
        IF NOT v_is_permanent AND v_msg.attempt_count < v_msg.max_attempts THEN
            v_next_status := 'RETRY_PENDING';
            v_backoff_sec := GREATEST(10, COALESCE(v_msg.retry_delay_seconds, 60)) * (2 ^ GREATEST(0, v_msg.attempt_count - 1));
            v_next_retry := NOW() + (v_backoff_sec || ' seconds')::INTERVAL;
        ELSE
            v_next_status := 'DEAD_LETTER';
        END IF;
    END IF;

    INSERT INTO public.communication_message_attempts (
        queue_id, school_id, attempt_number, channel, provider, sender_identity,
        started_at, completed_at, attempt_status, http_status,
        failure_category, failure_code, failure_message,
        provider_message_id, provider_response, worker_id
    ) VALUES (
        v_msg.id, v_msg.school_id, COALESCE(p_attempt_number, v_msg.attempt_count), v_msg.channel,
        COALESCE(p_provider_name, v_msg.provider_name), v_msg.sender_identity,
        COALESCE(v_msg.last_attempt_at, NOW()), NOW(), v_next_status, p_http_status,
        CASE WHEN v_st = 'FAILED' THEN v_fc ELSE NULL END, p_failure_code, p_failure_message,
        p_provider_message_id, COALESCE(p_provider_response, '{}'::JSONB), p_worker_id
    );

    UPDATE public.communication_message_queue
    SET status = v_next_status,
        provider_name = COALESCE(p_provider_name, provider_name),
        provider_message_id = COALESCE(p_provider_message_id, provider_message_id),
        provider_response = COALESCE(p_provider_response, provider_response),
        failure_category = CASE WHEN v_st = 'FAILED' THEN v_fc ELSE NULL END,
        failure_reason = CASE WHEN v_st = 'FAILED' THEN p_failure_message ELSE NULL END,
        actual_cost = COALESCE(p_actual_cost, CASE WHEN v_next_status IN ('SUBMITTED_TO_PROVIDER', 'DELIVERED', 'READ') THEN estimated_cost ELSE actual_cost END),
        submitted_at = CASE WHEN v_next_status IN ('SUBMITTED_TO_PROVIDER', 'DELIVERED', 'READ') THEN COALESCE(submitted_at, NOW()) ELSE submitted_at END,
        delivered_at = CASE WHEN v_next_status IN ('DELIVERED', 'READ') THEN COALESCE(delivered_at, NOW()) ELSE delivered_at END,
        read_at = CASE WHEN v_next_status = 'READ' THEN COALESCE(read_at, NOW()) ELSE read_at END,
        failed_at = CASE WHEN v_st = 'FAILED' THEN NOW() ELSE failed_at END,
        next_attempt_at = COALESCE(v_next_retry, next_attempt_at),
        worker_id = NULL,
        locked_until = NULL,
        updated_at = NOW()
    WHERE id = v_msg.id;

    INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, metadata)
    VALUES (
        v_msg.id, v_msg.school_id, v_next_status,
        CASE v_next_status
            WHEN 'SUBMITTED_TO_PROVIDER' THEN 'Submitted to Provider'
            WHEN 'DELIVERED' THEN 'Delivered Confirmed'
            WHEN 'READ' THEN 'Read Confirmed'
            WHEN 'RETRY_PENDING' THEN 'Retry Scheduled'
            ELSE 'Moved to Dead Letter Queue'
        END,
        CASE
            WHEN v_st = 'FAILED' THEN COALESCE(p_failure_message, v_fc)
            ELSE COALESCE(p_provider_name, v_msg.provider_name, 'Provider') || COALESCE(' | Ref: ' || p_provider_message_id, '')
        END,
        COALESCE(p_provider_response, '{}'::JSONB)
    );

    RETURN jsonb_build_object(
        'success', true,
        'queue_id', v_msg.id,
        'queue_code', v_msg.queue_code,
        'school_id', v_msg.school_id,
        'channel', v_msg.channel,
        'status', v_next_status
    );
END;
$$;

-- 14. Sync SMS Gateway Delivery Confirmation Events back into Message Queue
CREATE OR REPLACE FUNCTION public.fn_mq_sync_sms_gateway_event(
    p_message_uuid TEXT,
    p_event_type TEXT,
    p_device_id TEXT DEFAULT NULL,
    p_sim_slot INT DEFAULT NULL,
    p_subscription_id INT DEFAULT NULL,
    p_carrier_name TEXT DEFAULT NULL,
    p_failure_reason TEXT DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_msg RECORD;
    v_et TEXT := UPPER(TRIM(COALESCE(p_event_type, '')));
    v_next_status TEXT;
BEGIN
    SELECT * INTO v_msg
    FROM public.communication_message_queue
    WHERE provider_message_id = p_message_uuid
      AND channel = 'SMS'
    LIMIT 1;

    IF v_msg.id IS NULL THEN
        RETURN jsonb_build_object('success', true, 'matched', false);
    END IF;

    IF v_et = 'SMS_DELIVERED' THEN
        v_next_status := 'DELIVERED';
        UPDATE public.communication_message_queue
        SET status = 'DELIVERED',
            delivered_at = COALESCE(delivered_at, NOW()),
            submitted_at = COALESCE(submitted_at, NOW()),
            provider_response = provider_response || jsonb_build_object(
                'gateway_event', v_et,
                'device_id', p_device_id,
                'sim_slot', p_sim_slot,
                'subscription_id', p_subscription_id,
                'carrier_name', p_carrier_name
            ) || COALESCE(p_payload, '{}'::JSONB),
            updated_at = NOW()
        WHERE id = v_msg.id;

        INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, metadata)
        VALUES (
            v_msg.id, v_msg.school_id, 'DELIVERED',
            'SMS Delivered Confirmed by Carrier',
            'Device: ' || COALESCE(p_device_id, 'Gateway') || ' | SIM Slot: ' || COALESCE((p_sim_slot + 1)::TEXT, '-'),
            COALESCE(p_payload, '{}'::JSONB)
        );
    ELSIF v_et IN ('SMS_SENT', 'SMS_SUBMITTED') THEN
        v_next_status := CASE WHEN v_msg.status = 'DELIVERED' THEN 'DELIVERED' ELSE 'SUBMITTED_TO_PROVIDER' END;
        UPDATE public.communication_message_queue
        SET status = v_next_status,
            submitted_at = COALESCE(submitted_at, NOW()),
            provider_response = provider_response || jsonb_build_object(
                'gateway_event', v_et,
                'device_id', p_device_id,
                'sim_slot', p_sim_slot,
                'subscription_id', p_subscription_id,
                'carrier_name', p_carrier_name
            ),
            updated_at = NOW()
        WHERE id = v_msg.id;

        INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description)
        VALUES (
            v_msg.id, v_msg.school_id, v_et,
            CASE WHEN v_et = 'SMS_SENT' THEN 'SMS Sent via Mobile Carrier' ELSE 'SMS Submitted to Device Radio' END,
            'Device: ' || COALESCE(p_device_id, 'Gateway') || ' | Carrier: ' || COALESCE(p_carrier_name, 'SIM')
        );
    ELSIF v_et = 'SMS_FAILED' THEN
        RETURN public.fn_mq_record_attempt_result(
            v_msg.id,
            COALESCE(p_device_id, 'sms-gateway'),
            v_msg.attempt_count,
            'FAILED',
            'SHAMIIT SMS Gateway',
            p_message_uuid,
            COALESCE(p_payload, '{}'::JSONB),
            NULL,
            'TEMPORARY_PROVIDER_ERROR',
            'GATEWAY_SMS_FAILED',
            COALESCE(p_failure_reason, 'SMS delivery failed on gateway device'),
            NULL
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'matched', true,
        'queue_id', v_msg.id,
        'queue_code', v_msg.queue_code,
        'school_id', v_msg.school_id,
        'status', COALESCE(v_next_status, v_msg.status)
    );
END;
$$;

-- 15. Message & Bulk Actions (Single/Bulk Send, Schedule, Cancel, Retry, Pause, Resume, Change Priority, Delete Draft, Approve)
CREATE OR REPLACE FUNCTION public.fn_mq_bulk_action(
    p_school_id UUID,
    p_actor_id UUID,
    p_queue_ids UUID[],
    p_action TEXT,
    p_params JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_id UUID;
    v_msg RECORD;
    v_eligible INT := 0;
    v_ineligible INT := 0;
    v_outcomes JSONB := '[]'::JSONB;
    v_new_sched TIMESTAMPTZ := NULLIF(p_params->>'scheduled_at', '')::TIMESTAMPTZ;
    v_new_prio TEXT := UPPER(NULLIF(TRIM(COALESCE(p_params->>'priority', '')), ''));
BEGIN
    FOREACH v_id IN ARRAY p_queue_ids
    LOOP
        SELECT * INTO v_msg FROM public.communication_message_queue WHERE id = v_id AND school_id = p_school_id FOR UPDATE;
        IF v_msg.id IS NULL THEN
            v_ineligible := v_ineligible + 1;
            v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'success', false, 'reason', 'Message not found in institution');
            CONTINUE;
        END IF;

        IF v_act = 'send_now' THEN
            IF v_msg.status IN ('DRAFT', 'QUEUED', 'SCHEDULED', 'RETRY_PENDING', 'FAILED', 'DEAD_LETTER', 'AWAITING_APPROVAL') THEN
                UPDATE public.communication_message_queue
                SET status = 'QUEUED', scheduled_at = NOW(), next_attempt_at = NOW(),
                    schedule_mode = 'INSTANT', updated_at = NOW()
                WHERE id = v_id;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (v_id, p_school_id, 'QUEUED', 'Queued for Immediate Dispatch', 'Triggered via Send Now', p_actor_id);
                v_eligible := v_eligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);
            ELSE
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Cannot send message in status ' || v_msg.status);
            END IF;

        ELSIF v_act = 'schedule' THEN
            IF v_new_sched IS NULL THEN
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'scheduled_at is required');
            ELSIF v_msg.status IN ('DRAFT', 'SCHEDULED', 'QUEUED', 'RETRY_PENDING', 'FAILED', 'AWAITING_APPROVAL') THEN
                UPDATE public.communication_message_queue
                SET status = 'SCHEDULED', scheduled_at = v_new_sched, next_attempt_at = v_new_sched,
                    schedule_mode = 'SCHEDULED', updated_at = NOW()
                WHERE id = v_id;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (v_id, p_school_id, 'RESCHEDULED', 'Rescheduled Delivery', 'Scheduled for ' || v_new_sched::TEXT, p_actor_id);
                v_eligible := v_eligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);
            ELSE
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Cannot schedule message in status ' || v_msg.status);
            END IF;

        ELSIF v_act = 'cancel' THEN
            IF v_msg.status IN ('DRAFT', 'AWAITING_APPROVAL', 'SCHEDULED', 'QUEUED', 'RETRY_PENDING', 'FAILED') THEN
                UPDATE public.communication_message_queue
                SET status = 'CANCELLED', cancelled_at = NOW(), updated_at = NOW()
                WHERE id = v_id;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (v_id, p_school_id, 'CANCELLED', 'Message Cancelled', COALESCE(p_params->>'reason', 'Cancelled by administrator'), p_actor_id);
                v_eligible := v_eligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);
            ELSE
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Cannot cancel message in status ' || v_msg.status);
            END IF;

        ELSIF v_act = 'retry' THEN
            IF v_msg.status IN ('FAILED', 'DEAD_LETTER', 'RETRY_PENDING') THEN
                UPDATE public.communication_message_queue
                SET status = 'QUEUED', next_attempt_at = NOW(),
                    max_attempts = GREATEST(max_attempts, attempt_count + 1),
                    updated_at = NOW()
                WHERE id = v_id;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (v_id, p_school_id, 'QUEUED', 'Manual Retry Queued', 'Re-queued for immediate retry', p_actor_id);
                v_eligible := v_eligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);
            ELSE
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Only Failed/Dead-Letter/Retry-Pending messages can be retried');
            END IF;

        ELSIF v_act = 'change_priority' AND v_new_prio IN ('LOW', 'NORMAL', 'HIGH', 'CRITICAL') THEN
            UPDATE public.communication_message_queue SET priority = v_new_prio, updated_at = NOW() WHERE id = v_id;
            INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
            VALUES (v_id, p_school_id, 'EDITED', 'Priority Updated', 'Priority set to ' || v_new_prio, p_actor_id);
            v_eligible := v_eligible + 1;
            v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);

        ELSIF v_act = 'delete_draft' THEN
            IF v_msg.status = 'DRAFT' THEN
                DELETE FROM public.communication_message_queue WHERE id = v_id;
                v_eligible := v_eligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);
            ELSE
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Only DRAFT messages can be deleted');
            END IF;

        ELSIF v_act = 'approve' THEN
            IF v_msg.status = 'AWAITING_APPROVAL' THEN
                UPDATE public.communication_message_queue
                SET status = CASE WHEN scheduled_at > NOW() + INTERVAL '5 seconds' THEN 'SCHEDULED' ELSE 'QUEUED' END,
                    approved_by = p_actor_id, approved_at = NOW(), updated_at = NOW()
                WHERE id = v_id;
                INSERT INTO public.communication_delivery_events (queue_id, school_id, event_type, title, description, actor_id)
                VALUES (v_id, p_school_id, 'QUEUED', 'Approved for Dispatch', 'Approved by administrator', p_actor_id);
                v_eligible := v_eligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', true);
            ELSE
                v_ineligible := v_ineligible + 1;
                v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Not awaiting approval');
            END IF;

        ELSE
            v_ineligible := v_ineligible + 1;
            v_outcomes := v_outcomes || jsonb_build_object('queue_id', v_id, 'queue_code', v_msg.queue_code, 'success', false, 'reason', 'Unsupported action: ' || v_act);
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'action', v_act,
        'eligible_count', v_eligible,
        'ineligible_count', v_ineligible,
        'outcomes', v_outcomes
    );
END;
$$;

-- 16. Save / Load Per-Message-Type Delivery Rules & Channel Configs
CREATE OR REPLACE FUNCTION public.fn_mq_get_configuration(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_rules JSONB;
    v_channels JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.message_type ASC, r.channel ASC), '[]'::JSONB)
    INTO v_rules
    FROM public.communication_delivery_rules r
    WHERE r.school_id = p_school_id;

    WITH chan_list AS (
        SELECT unnest(ARRAY['EMAIL','SMS','WHATSAPP','IN_APP','PUSH','OTHER']) AS ch
    )
    SELECT COALESCE(jsonb_agg(public.fn_mq_resolve_channel_config(p_school_id, ch) ORDER BY array_position(ARRAY['EMAIL','SMS','WHATSAPP','IN_APP','PUSH','OTHER'], ch)), '[]'::JSONB)
    INTO v_channels
    FROM chan_list;

    RETURN jsonb_build_object(
        'success', true,
        'rules', v_rules,
        'channels', v_channels
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_mq_save_delivery_rule(
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_mt TEXT := UPPER(TRIM(COALESCE(p_payload->>'message_type', 'DEFAULT')));
    v_ch TEXT := UPPER(TRIM(COALESCE(p_payload->>'channel', 'ALL')));
    v_row RECORD;
BEGIN
    INSERT INTO public.communication_delivery_rules (
        school_id, message_type, channel, delivery_mode, scheduled_time, frequency,
        send_rate, rate_interval, max_concurrent_workers, daily_quota, monthly_quota,
        daily_budget, monthly_budget, budget_policy, institution_timezone,
        enable_queue_processing, enable_priority_queue, enable_quiet_hours,
        quiet_hours_start, quiet_hours_end, enable_auto_retry, max_retries,
        retry_delay_seconds, default_priority, sender_override, is_active, updated_by, updated_at
    ) VALUES (
        p_school_id, v_mt, v_ch,
        UPPER(COALESCE(p_payload->>'delivery_mode', 'INSTANT')),
        NULLIF(p_payload->>'scheduled_time', ''),
        UPPER(COALESCE(p_payload->>'frequency', 'ONE_TIME')),
        GREATEST(1, COALESCE((p_payload->>'send_rate')::INT, 100)),
        UPPER(COALESCE(p_payload->>'rate_interval', 'MINUTE')),
        GREATEST(1, COALESCE((p_payload->>'max_concurrent_workers')::INT, 2)),
        GREATEST(1, COALESCE((p_payload->>'daily_quota')::INT, 5000)),
        GREATEST(1, COALESCE((p_payload->>'monthly_quota')::INT, 100000)),
        GREATEST(0, COALESCE((p_payload->>'daily_budget')::NUMERIC, 1000)),
        GREATEST(0, COALESCE((p_payload->>'monthly_budget')::NUMERIC, 25000)),
        UPPER(COALESCE(p_payload->>'budget_policy', 'PAUSE')),
        COALESCE(NULLIF(p_payload->>'institution_timezone', ''), 'Asia/Kolkata'),
        COALESCE((p_payload->>'enable_queue_processing')::BOOLEAN, TRUE),
        COALESCE((p_payload->>'enable_priority_queue')::BOOLEAN, TRUE),
        COALESCE((p_payload->>'enable_quiet_hours')::BOOLEAN, FALSE),
        COALESCE(NULLIF(p_payload->>'quiet_hours_start', ''), '21:00'),
        COALESCE(NULLIF(p_payload->>'quiet_hours_end', ''), '07:00'),
        COALESCE((p_payload->>'enable_auto_retry')::BOOLEAN, TRUE),
        GREATEST(0, COALESCE((p_payload->>'max_retries')::INT, 3)),
        GREATEST(5, COALESCE((p_payload->>'retry_delay_seconds')::INT, 60)),
        UPPER(COALESCE(p_payload->>'default_priority', 'NORMAL')),
        NULLIF(p_payload->>'sender_override', ''),
        COALESCE((p_payload->>'is_active')::BOOLEAN, TRUE),
        p_actor_id,
        NOW()
    )
    ON CONFLICT (school_id, message_type, channel) DO UPDATE SET
        delivery_mode = EXCLUDED.delivery_mode,
        scheduled_time = EXCLUDED.scheduled_time,
        frequency = EXCLUDED.frequency,
        send_rate = EXCLUDED.send_rate,
        rate_interval = EXCLUDED.rate_interval,
        max_concurrent_workers = EXCLUDED.max_concurrent_workers,
        daily_quota = EXCLUDED.daily_quota,
        monthly_quota = EXCLUDED.monthly_quota,
        daily_budget = EXCLUDED.daily_budget,
        monthly_budget = EXCLUDED.monthly_budget,
        budget_policy = EXCLUDED.budget_policy,
        institution_timezone = EXCLUDED.institution_timezone,
        enable_queue_processing = EXCLUDED.enable_queue_processing,
        enable_priority_queue = EXCLUDED.enable_priority_queue,
        enable_quiet_hours = EXCLUDED.enable_quiet_hours,
        quiet_hours_start = EXCLUDED.quiet_hours_start,
        quiet_hours_end = EXCLUDED.quiet_hours_end,
        enable_auto_retry = EXCLUDED.enable_auto_retry,
        max_retries = EXCLUDED.max_retries,
        retry_delay_seconds = EXCLUDED.retry_delay_seconds,
        default_priority = EXCLUDED.default_priority,
        sender_override = EXCLUDED.sender_override,
        is_active = EXCLUDED.is_active,
        updated_by = EXCLUDED.updated_by,
        updated_at = NOW()
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', true, 'rule', to_jsonb(v_row));
END;
$$;

-- 17. Save Channel Configuration (supports System Config & Message Queue Channel Settings)
CREATE OR REPLACE FUNCTION public.fn_mq_save_channel_config(
    p_school_id UUID, -- NULL updates global fallback, non-null updates school
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ch TEXT := UPPER(TRIM(COALESCE(p_payload->>'channel', 'EMAIL')));
    v_existing RECORD;
    v_row RECORD;
    v_sms_norm TEXT;
    v_sim_verify JSONB;
    v_is_configured BOOLEAN;
    v_conn_status TEXT;
BEGIN
    SELECT * INTO v_existing
    FROM public.communication_channel_configs
    WHERE channel = v_ch AND ((p_school_id IS NULL AND school_id IS NULL) OR school_id = p_school_id)
    LIMIT 1;

    v_sms_norm := CASE WHEN v_ch = 'SMS' AND NULLIF(p_payload->>'sms_sender_number', '') IS NOT NULL
        THEN public.fn_comm_normalize_phone(p_payload->>'sms_sender_number')
        ELSE v_existing.sms_sender_number END;

    IF v_ch = 'SMS' AND v_sms_norm IS NOT NULL THEN
        v_sim_verify := public.fn_mq_verify_sms_gateway_sender(p_school_id, v_sms_norm);
        v_is_configured := COALESCE((v_sim_verify->>'matched')::BOOLEAN, FALSE);
        v_conn_status := CASE
            WHEN COALESCE((v_sim_verify->>'connected')::BOOLEAN, FALSE) THEN 'CONNECTED'
            WHEN v_is_configured THEN 'DISCONNECTED'
            ELSE 'NOT_CONFIGURED'
        END;
    ELSIF v_ch = 'EMAIL' THEN
        v_is_configured := (NULLIF(COALESCE(p_payload->>'smtp_host', v_existing.smtp_host), '') IS NOT NULL);
        v_conn_status := CASE WHEN v_is_configured THEN 'CONNECTED' ELSE 'NOT_CONFIGURED' END;
    ELSIF v_ch = 'IN_APP' THEN
        v_is_configured := TRUE;
        v_conn_status := 'CONNECTED';
    ELSE
        v_is_configured := COALESCE((p_payload->>'is_configured')::BOOLEAN, v_existing.is_configured, FALSE);
        v_conn_status := COALESCE(NULLIF(p_payload->>'connection_status', ''), v_existing.connection_status, 'NOT_CONFIGURED');
    END IF;

    IF v_existing.id IS NOT NULL THEN
        UPDATE public.communication_channel_configs
        SET provider_code = COALESCE(NULLIF(p_payload->>'provider_code', ''), provider_code),
            provider_name = COALESCE(NULLIF(p_payload->>'provider_name', ''), provider_name),
            is_enabled = COALESCE((p_payload->>'is_enabled')::BOOLEAN, is_enabled),
            is_configured = v_is_configured,
            connection_status = v_conn_status,
            sender_email = COALESCE(NULLIF(p_payload->>'sender_email', ''), sender_email),
            sender_name = COALESCE(NULLIF(p_payload->>'sender_name', ''), sender_name),
            reply_to_email = COALESCE(NULLIF(p_payload->>'reply_to_email', ''), reply_to_email),
            smtp_host = COALESCE(NULLIF(p_payload->>'smtp_host', ''), smtp_host),
            smtp_port = COALESCE((p_payload->>'smtp_port')::INT, smtp_port),
            smtp_encryption = COALESCE(NULLIF(p_payload->>'smtp_encryption', ''), smtp_encryption),
            smtp_user = COALESCE(NULLIF(p_payload->>'smtp_user', ''), smtp_user),
            smtp_password_enc = CASE
                WHEN NULLIF(p_payload->>'smtp_password', '') IS NOT NULL AND p_payload->>'smtp_password' <> '••••••••'
                THEN p_payload->>'smtp_password'
                ELSE smtp_password_enc
            END,
            sms_sender_number = COALESCE(v_sms_norm, sms_sender_number),
            sms_gateway_device_id = COALESCE(NULLIF(v_sim_verify->>'device_id', ''), NULLIF(p_payload->>'sms_gateway_device_id', ''), sms_gateway_device_id),
            sms_gateway_subscription_id = COALESCE((v_sim_verify->>'subscription_id')::INT, (p_payload->>'sms_gateway_subscription_id')::INT, sms_gateway_subscription_id),
            whatsapp_sender_number = COALESCE(NULLIF(p_payload->>'whatsapp_sender_number', ''), whatsapp_sender_number),
            rate_limit_count = COALESCE((p_payload->>'rate_limit_count')::INT, rate_limit_count),
            rate_limit_interval = COALESCE(NULLIF(p_payload->>'rate_limit_interval', ''), rate_limit_interval),
            daily_quota = COALESCE((p_payload->>'daily_quota')::INT, daily_quota),
            monthly_quota = COALESCE((p_payload->>'monthly_quota')::INT, monthly_quota),
            daily_budget = COALESCE((p_payload->>'daily_budget')::NUMERIC, daily_budget),
            monthly_budget = COALESCE((p_payload->>'monthly_budget')::NUMERIC, monthly_budget),
            cost_per_unit = COALESCE((p_payload->>'cost_per_unit')::NUMERIC, cost_per_unit),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_existing.id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.communication_channel_configs (
            school_id, channel, provider_code, provider_name, is_enabled, is_configured, connection_status,
            sender_email, sender_name, reply_to_email, smtp_host, smtp_port, smtp_encryption, smtp_user, smtp_password_enc,
            sms_sender_number, sms_gateway_device_id, sms_gateway_subscription_id, whatsapp_sender_number,
            rate_limit_count, rate_limit_interval, daily_quota, monthly_quota, daily_budget, monthly_budget, cost_per_unit, updated_by
        ) VALUES (
            p_school_id, v_ch,
            COALESCE(NULLIF(p_payload->>'provider_code', ''), v_ch),
            COALESCE(NULLIF(p_payload->>'provider_name', ''), v_ch),
            COALESCE((p_payload->>'is_enabled')::BOOLEAN, TRUE),
            v_is_configured, v_conn_status,
            NULLIF(p_payload->>'sender_email', ''), NULLIF(p_payload->>'sender_name', ''), NULLIF(p_payload->>'reply_to_email', ''),
            NULLIF(p_payload->>'smtp_host', ''), COALESCE((p_payload->>'smtp_port')::INT, 587),
            COALESCE(NULLIF(p_payload->>'smtp_encryption', ''), 'STARTTLS'),
            NULLIF(p_payload->>'smtp_user', ''),
            NULLIF(p_payload->>'smtp_password', ''),
            v_sms_norm,
            NULLIF(v_sim_verify->>'device_id', ''),
            (v_sim_verify->>'subscription_id')::INT,
            NULLIF(p_payload->>'whatsapp_sender_number', ''),
            COALESCE((p_payload->>'rate_limit_count')::INT, 60),
            COALESCE(NULLIF(p_payload->>'rate_limit_interval', ''), 'MINUTE'),
            COALESCE((p_payload->>'daily_quota')::INT, 5000),
            COALESCE((p_payload->>'monthly_quota')::INT, 100000),
            COALESCE((p_payload->>'daily_budget')::NUMERIC, 500),
            COALESCE((p_payload->>'monthly_budget')::NUMERIC, 10000),
            COALESCE((p_payload->>'cost_per_unit')::NUMERIC, 0),
            p_actor_id
        ) RETURNING * INTO v_row;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'channel', v_ch,
        'config', public.fn_mq_resolve_channel_config(p_school_id, v_ch),
        'sim_verification', v_sim_verify
    );
END;
$$;

-- 18. Recurring Schedule Management & Execution
CREATE OR REPLACE FUNCTION public.fn_mq_upsert_schedule(
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(p_payload->>'id', '')::UUID;
    v_code TEXT;
    v_row RECORD;
    v_start TIMESTAMPTZ := COALESCE(NULLIF(p_payload->>'start_at', '')::TIMESTAMPTZ, NOW());
BEGIN
    IF v_id IS NOT NULL THEN
        UPDATE public.communication_schedules
        SET title = COALESCE(NULLIF(p_payload->>'title', ''), title),
            email_subject = COALESCE(p_payload->>'email_subject', email_subject),
            message_body = COALESCE(NULLIF(p_payload->>'message_body', ''), message_body),
            html_body = COALESCE(p_payload->>'html_body', html_body),
            frequency = UPPER(COALESCE(NULLIF(p_payload->>'frequency', ''), frequency)),
            interval_value = GREATEST(1, COALESCE((p_payload->>'interval_value')::INT, interval_value)),
            weekdays = COALESCE(p_payload->'weekdays', weekdays),
            day_of_month = COALESCE((p_payload->>'day_of_month')::INT, day_of_month),
            timezone = COALESCE(NULLIF(p_payload->>'timezone', ''), timezone),
            end_at = COALESCE(NULLIF(p_payload->>'end_at', '')::TIMESTAMPTZ, end_at),
            max_occurrences = COALESCE((p_payload->>'max_occurrences')::INT, max_occurrences),
            send_rate = GREATEST(1, COALESCE((p_payload->>'send_rate')::INT, send_rate)),
            rate_interval = UPPER(COALESCE(NULLIF(p_payload->>'rate_interval', ''), rate_interval)),
            priority = UPPER(COALESCE(NULLIF(p_payload->>'priority', ''), priority)),
            updated_at = NOW()
        WHERE id = v_id AND school_id = p_school_id
        RETURNING * INTO v_row;
    ELSE
        v_code := 'SCH-' || LPAD(nextval('public.seq_comm_schedule_code')::TEXT, 5, '0');
        INSERT INTO public.communication_schedules (
            schedule_code, school_id, campus_id, message_type, channel, title, email_subject,
            message_body, html_body, audience_filter, dynamic_variables,
            frequency, interval_value, weekdays, day_of_month, timezone,
            start_at, end_at, max_occurrences, next_run_at, status,
            send_rate, rate_interval, priority, created_by
        ) VALUES (
            v_code, p_school_id, NULLIF(p_payload->>'campus_id', '')::UUID,
            UPPER(COALESCE(p_payload->>'message_type', 'GENERAL_BROADCAST')),
            UPPER(COALESCE(p_payload->>'channel', 'EMAIL')),
            COALESCE(p_payload->>'title', 'Recurring Notification'),
            p_payload->>'email_subject',
            COALESCE(p_payload->>'message_body', ''),
            p_payload->>'html_body',
            COALESCE(p_payload->'audience_filter', '{}'::JSONB),
            COALESCE(p_payload->'dynamic_variables', '{}'::JSONB),
            UPPER(COALESCE(p_payload->>'frequency', 'WEEKLY')),
            GREATEST(1, COALESCE((p_payload->>'interval_value')::INT, 1)),
            COALESCE(p_payload->'weekdays', '[]'::JSONB),
            (p_payload->>'day_of_month')::INT,
            COALESCE(NULLIF(p_payload->>'timezone', ''), 'Asia/Kolkata'),
            v_start,
            NULLIF(p_payload->>'end_at', '')::TIMESTAMPTZ,
            (p_payload->>'max_occurrences')::INT,
            v_start,
            'ACTIVE',
            GREATEST(1, COALESCE((p_payload->>'send_rate')::INT, 100)),
            UPPER(COALESCE(p_payload->>'rate_interval', 'MINUTE')),
            UPPER(COALESCE(p_payload->>'priority', 'NORMAL')),
            p_actor_id
        ) RETURNING * INTO v_row;
    END IF;

    RETURN jsonb_build_object('success', true, 'schedule', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_mq_process_due_schedules()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sch RECORD;
    v_enq JSONB;
    v_next TIMESTAMPTZ;
    v_step INTERVAL;
    v_processed INT := 0;
BEGIN
    FOR v_sch IN
        SELECT *
        FROM public.communication_schedules
        WHERE status = 'ACTIVE'
          AND next_run_at IS NOT NULL
          AND next_run_at <= NOW()
        FOR UPDATE SKIP LOCKED
    LOOP
        IF (v_sch.end_at IS NOT NULL AND NOW() > v_sch.end_at)
           OR (v_sch.max_occurrences IS NOT NULL AND v_sch.occurrences_created >= v_sch.max_occurrences) THEN
            UPDATE public.communication_schedules SET status = 'COMPLETED', updated_at = NOW() WHERE id = v_sch.id;
            CONTINUE;
        END IF;

        v_enq := public.fn_mq_enqueue_messages(
            v_sch.school_id,
            v_sch.created_by,
            jsonb_build_object(
                'channel', v_sch.channel,
                'message_type', v_sch.message_type,
                'message_title', v_sch.title,
                'email_subject', v_sch.email_subject,
                'message_body', v_sch.message_body,
                'html_body', v_sch.html_body,
                'dynamic_variables', v_sch.dynamic_variables,
                'schedule_id', v_sch.id,
                'schedule_mode', 'RECURRING',
                'frequency', v_sch.frequency,
                'priority', v_sch.priority,
                'source_module', 'RECURRING_SCHEDULE',
                'source_entity_id', v_sch.id,
                'idempotency_prefix', 'sched:' || v_sch.id::TEXT || ':' || (v_sch.occurrences_created + 1)::TEXT,
                'audience_type', COALESCE(v_sch.audience_filter->>'audience_type', 'INSTITUTION'),
                'target_class', v_sch.audience_filter->>'target_class',
                'target_section', v_sch.audience_filter->>'target_section',
                'target_department', v_sch.audience_filter->>'target_department',
                'target_user_ids', COALESCE(v_sch.audience_filter->'target_user_ids', '[]'::JSONB)
            )
        );

        v_step := CASE v_sch.frequency
            WHEN 'PER_SECOND' THEN (v_sch.interval_value || ' seconds')::INTERVAL
            WHEN 'PER_MINUTE' THEN (v_sch.interval_value || ' minutes')::INTERVAL
            WHEN 'HOURLY'     THEN (v_sch.interval_value || ' hours')::INTERVAL
            WHEN 'DAILY'      THEN (v_sch.interval_value || ' days')::INTERVAL
            WHEN 'WEEKLY'     THEN ((v_sch.interval_value * 7) || ' days')::INTERVAL
            WHEN 'MONTHLY'    THEN (v_sch.interval_value || ' months')::INTERVAL
            ELSE (v_sch.interval_value || ' days')::INTERVAL
        END;
        v_next := v_sch.next_run_at + v_step;

        UPDATE public.communication_schedules
        SET occurrences_created = occurrences_created + 1,
            last_run_at = NOW(),
            next_run_at = v_next,
            status = CASE
                WHEN (max_occurrences IS NOT NULL AND (occurrences_created + 1) >= max_occurrences)
                  OR (end_at IS NOT NULL AND v_next > end_at)
                THEN 'COMPLETED'
                ELSE 'ACTIVE'
            END,
            updated_at = NOW()
        WHERE id = v_sch.id;

        v_processed := v_processed + 1;
    END LOOP;

    RETURN jsonb_build_object('success', true, 'schedules_processed', v_processed);
END;
$$;

-- 19. Cost & Usage Analytics
CREATE OR REPLACE FUNCTION public.fn_mq_get_analytics(
    p_school_id UUID,
    p_days INT DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_since TIMESTAMPTZ := NOW() - (GREATEST(1, COALESCE(p_days, 30)) || ' days')::INTERVAL;
    v_summary JSONB;
    v_by_channel JSONB;
    v_by_day JSONB;
    v_by_campus JSONB;
BEGIN
    SELECT jsonb_build_object(
        'total_messages', COUNT(*),
        'successful_deliveries', COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ')),
        'submitted_awaiting_receipt', COUNT(*) FILTER (WHERE status = 'SUBMITTED_TO_PROVIDER'),
        'failed_deliveries', COUNT(*) FILTER (WHERE status IN ('FAILED', 'DEAD_LETTER')),
        'retried_messages', COUNT(*) FILTER (WHERE attempt_count > 1),
        'suppressed_messages', COUNT(*) FILTER (WHERE status = 'SUPPRESSED'),
        'estimated_cost', COALESCE(SUM(estimated_cost), 0),
        'actual_cost', COALESCE(SUM(COALESCE(actual_cost, 0)), 0)
    ) INTO v_summary
    FROM public.communication_message_queue
    WHERE school_id = p_school_id AND created_at >= v_since;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'channel', channel,
        'total', cnt,
        'delivered', deliv,
        'failed', fail,
        'estimated_cost', est_c,
        'actual_cost', act_c
    )), '[]'::JSONB)
    INTO v_by_channel
    FROM (
        SELECT channel,
               COUNT(*) AS cnt,
               COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ')) AS deliv,
               COUNT(*) FILTER (WHERE status IN ('FAILED', 'DEAD_LETTER')) AS fail,
               COALESCE(SUM(estimated_cost), 0) AS est_c,
               COALESCE(SUM(COALESCE(actual_cost, 0)), 0) AS act_c
        FROM public.communication_message_queue
        WHERE school_id = p_school_id AND created_at >= v_since
        GROUP BY channel
    ) c;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'day', d,
        'total', cnt,
        'delivered', deliv,
        'failed', fail,
        'estimated_cost', est_c
    ) ORDER BY d ASC), '[]'::JSONB)
    INTO v_by_day
    FROM (
        SELECT to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS d,
               COUNT(*) AS cnt,
               COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ')) AS deliv,
               COUNT(*) FILTER (WHERE status IN ('FAILED', 'DEAD_LETTER')) AS fail,
               COALESCE(SUM(estimated_cost), 0) AS est_c
        FROM public.communication_message_queue
        WHERE school_id = p_school_id AND created_at >= v_since
        GROUP BY 1
    ) dy;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'campus_name', COALESCE(c.name, 'Main Campus'),
        'total', cnt,
        'delivered', deliv,
        'estimated_cost', est_c
    )), '[]'::JSONB)
    INTO v_by_campus
    FROM (
        SELECT campus_id, COUNT(*) AS cnt, COUNT(*) FILTER (WHERE status IN ('DELIVERED', 'READ')) AS deliv, COALESCE(SUM(estimated_cost), 0) AS est_c
        FROM public.communication_message_queue
        WHERE school_id = p_school_id AND created_at >= v_since
        GROUP BY campus_id
    ) cm
    LEFT JOIN public.campuses c ON c.id = cm.campus_id;

    RETURN jsonb_build_object(
        'success', true,
        'summary', v_summary,
        'by_channel', v_by_channel,
        'by_day', v_by_day,
        'by_campus', v_by_campus
    );
END;
$$;

-- 20. Fee Management -> Message Queue Integration SP
CREATE OR REPLACE FUNCTION public.fn_mq_enqueue_fee_notification(
    p_school_id UUID,
    p_actor_id UUID,
    p_invoice_id UUID DEFAULT NULL,
    p_student_id UUID DEFAULT NULL,
    p_channels TEXT[] DEFAULT ARRAY['EMAIL', 'SMS'],
    p_event_kind TEXT DEFAULT 'INVOICE_GENERATED', -- INVOICE_GENERATED | FEE_REMINDER
    p_custom_message TEXT DEFAULT NULL,
    p_schedule_at TIMESTAMPTZ DEFAULT NULL,
    p_html_override TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_inv RECORD;
    v_stu RECORD;
    v_parent RECORD;
    v_school_name TEXT;
    v_ch TEXT;
    v_results JSONB := '[]'::JSONB;
    v_total_queued INT := 0;
    v_target_name TEXT;
    v_target_type TEXT;
    v_target_uid UUID;
    v_email TEXT;
    v_phone TEXT;
    v_title TEXT;
    v_subj TEXT;
    v_body TEXT;
    v_vars JSONB;
    v_enq JSONB;
    v_inv_amt NUMERIC := 0;
    v_due_str TEXT := '';
    v_inv_num TEXT := '';
BEGIN
    SELECT name INTO v_school_name FROM public.schools WHERE id = p_school_id;

    IF p_invoice_id IS NOT NULL THEN
        SELECT * INTO v_inv FROM public.student_fee_invoices WHERE id = p_invoice_id AND school_id = p_school_id;
        IF v_inv.id IS NOT NULL AND p_student_id IS NULL THEN
            p_student_id := v_inv.student_id;
        END IF;
    ELSIF p_student_id IS NOT NULL THEN
        SELECT * INTO v_inv
        FROM public.student_fee_invoices
        WHERE student_id = p_student_id AND school_id = p_school_id AND status NOT IN ('Paid', 'Voided', 'Cancelled')
        ORDER BY due_date ASC
        LIMIT 1;
    END IF;

    SELECT * INTO v_stu FROM public.profiles WHERE id = p_student_id AND school_id = p_school_id;
    IF v_stu.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Student profile not found');
    END IF;

    SELECT * INTO v_parent
    FROM public.profiles
    WHERE school_id = p_school_id AND ward_student_id = v_stu.id AND LOWER(role) = 'parent'
    LIMIT 1;

    v_target_uid := COALESCE(v_parent.id, v_stu.id);
    v_target_name := COALESCE(NULLIF(v_parent.full_name, ''), NULLIF(v_stu.father_name, ''), NULLIF(v_stu.mother_name, ''), NULLIF(v_stu.local_guardian, ''), v_stu.full_name);
    v_target_type := CASE WHEN v_parent.id IS NOT NULL OR NULLIF(v_stu.father_phone, '') IS NOT NULL THEN 'PARENT' ELSE 'STUDENT' END;

    v_email := COALESCE(NULLIF(v_parent.email, ''), NULLIF(v_stu.guardian_email, ''), NULLIF(v_stu.email, ''));
    v_phone := COALESCE(NULLIF(v_parent.phone, ''), NULLIF(v_stu.father_phone, ''), NULLIF(v_stu.mother_phone, ''), NULLIF(v_stu.guardian_phone, ''), NULLIF(v_stu.phone, ''));

    v_inv_amt := COALESCE(v_inv.balance_amount, v_inv.total_billed, 0);
    v_due_str := COALESCE(to_char(v_inv.due_date, 'DD Mon YYYY'), to_char(CURRENT_DATE + 10, 'DD Mon YYYY'));
    v_inv_num := COALESCE(v_inv.invoice_number, 'FEE-DUE');

    IF p_event_kind = 'FEE_REMINDER' THEN
        v_title := 'Fee Payment Reminder - ' || v_stu.full_name;
        v_subj := '[' || COALESCE(v_school_name, 'EduSHAMIIT') || '] Fee Reminder ' || v_inv_num || ' - Due ' || v_due_str;
        v_body := COALESCE(NULLIF(TRIM(p_custom_message), ''),
            'Dear {{parent_name}}, reminder for {{student_name}} ({{class_name}}): fee invoice ' || v_inv_num ||
            ' of Rs. {{fee_amount}} is due on {{due_date}}. Please complete payment at your earliest convenience. - {{institution_name}}');
    ELSE
        v_title := 'Fee Invoice ' || v_inv_num || ' - ' || v_stu.full_name;
        v_subj := '[' || COALESCE(v_school_name, 'EduSHAMIIT') || '] Fee Invoice ' || v_inv_num || ' - Due ' || v_due_str;
        v_body := COALESCE(NULLIF(TRIM(p_custom_message), ''),
            'Dear {{parent_name}}, fee invoice ' || v_inv_num || ' of Rs. {{fee_amount}} for {{student_name}} ({{class_name}}) has been generated. Due date: {{due_date}}. - {{institution_name}}');
    END IF;

    v_vars := jsonb_build_object(
        'student_name', v_stu.full_name,
        'parent_name', v_target_name,
        'class_name', COALESCE(v_stu.class, ''),
        'admission_number', COALESCE(v_stu.admission_number, ''),
        'fee_amount', TO_CHAR(v_inv_amt, 'FM99,99,990.00'),
        'due_date', v_due_str,
        'invoice_number', v_inv_num,
        'institution_name', COALESCE(v_school_name, 'EduSHAMIIT')
    );

    FOREACH v_ch IN ARRAY COALESCE(p_channels, ARRAY['EMAIL', 'SMS'])
    LOOP
        v_ch := UPPER(TRIM(v_ch));
        v_enq := public.fn_mq_enqueue_messages(
            p_school_id,
            p_actor_id,
            jsonb_build_object(
                'channel', v_ch,
                'message_type', 'FEE_NOTIFICATION',
                'source_module', 'STUDENT_FEES',
                'source_entity_id', COALESCE(v_inv.id, v_stu.id),
                'message_title', v_title,
                'email_subject', v_subj,
                'message_body', v_body,
                'html_body', CASE WHEN v_ch = 'EMAIL' THEN p_html_override ELSE NULL END,
                'schedule_mode', CASE WHEN p_schedule_at IS NOT NULL AND p_schedule_at > NOW() THEN 'SCHEDULED' ELSE 'INSTANT' END,
                'scheduled_at', p_schedule_at,
                'priority', 'HIGH',
                'dynamic_variables', v_vars,
                'metadata', jsonb_build_object('student_id', v_stu.id, 'invoice_id', v_inv.id, 'invoice_number', v_inv_num, 'event_kind', p_event_kind),
                'recipients', jsonb_build_array(jsonb_build_object(
                    'user_id', v_target_uid,
                    'full_name', v_target_name,
                    'recipient_type', v_target_type,
                    'email', v_email,
                    'phone', v_phone,
                    'class_name', COALESCE(v_stu.class, ''),
                    'student_name', v_stu.full_name,
                    'parent_name', v_target_name
                ))
            )
        );
        v_total_queued := v_total_queued + COALESCE((v_enq->>'queued_count')::INT, 0);
        v_results := v_results || jsonb_build_object('channel', v_ch, 'result', v_enq);
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'queued_count', v_total_queued,
        'channels', v_results
    );
END;
$$;

-- 21. Staff Salary Management -> Message Queue Integration SP
CREATE OR REPLACE FUNCTION public.fn_mq_enqueue_salary_notification(
    p_school_id UUID,
    p_actor_id UUID,
    p_payout_id UUID DEFAULT NULL,
    p_staff_id UUID DEFAULT NULL,
    p_month_str TEXT DEFAULT NULL,
    p_channels TEXT[] DEFAULT ARRAY['EMAIL', 'SMS'],
    p_custom_message TEXT DEFAULT NULL,
    p_schedule_at TIMESTAMPTZ DEFAULT NULL,
    p_html_override TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_pay RECORD;
    v_staff RECORD;
    v_school_name TEXT;
    v_ch TEXT;
    v_results JSONB := '[]'::JSONB;
    v_total_queued INT := 0;
    v_title TEXT;
    v_subj TEXT;
    v_body TEXT;
    v_vars JSONB;
    v_enq JSONB;
    v_net_amt NUMERIC := 0;
    v_ps_num TEXT := '';
    v_mstr TEXT := COALESCE(NULLIF(p_month_str, ''), to_char(CURRENT_DATE, 'YYYY-MM'));
BEGIN
    SELECT name INTO v_school_name FROM public.schools WHERE id = p_school_id;

    IF p_payout_id IS NOT NULL THEN
        SELECT * INTO v_pay FROM public.staff_salary_payouts WHERE id = p_payout_id AND school_id = p_school_id;
        IF v_pay.id IS NOT NULL AND p_staff_id IS NULL THEN
            p_staff_id := v_pay.staff_id;
        END IF;
    ELSIF p_staff_id IS NOT NULL THEN
        SELECT * INTO v_pay
        FROM public.staff_salary_payouts
        WHERE staff_id = p_staff_id AND school_id = p_school_id
          AND (p_month_str IS NULL OR month_str = p_month_str)
        ORDER BY created_at DESC
        LIMIT 1;
    END IF;

    SELECT * INTO v_staff FROM public.profiles WHERE id = p_staff_id AND school_id = p_school_id;
    IF v_staff.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Staff profile not found');
    END IF;

    v_net_amt := COALESCE(v_pay.net_pay, 0);
    v_ps_num := COALESCE(v_pay.payslip_number, 'PS-' || v_mstr);
    v_mstr := COALESCE(v_pay.month_str, v_mstr);

    v_title := 'Salary Payslip ' || v_ps_num || ' (' || v_mstr || ') - ' || v_staff.full_name;
    v_subj := '[' || COALESCE(v_school_name, 'EduSHAMIIT') || '] Salary Advice ' || v_mstr || ' - ' || v_ps_num;
    v_body := COALESCE(NULLIF(TRIM(p_custom_message), ''),
        'Dear {{teacher_name}}, your salary payslip ' || v_ps_num || ' for ' || v_mstr ||
        ' (Net Pay: Rs. {{fee_amount}}, Status: ' || COALESCE(v_pay.payment_status, 'Processed') ||
        ') has been processed. - {{institution_name}}');

    v_vars := jsonb_build_object(
        'teacher_name', v_staff.full_name,
        'fee_amount', TO_CHAR(v_net_amt, 'FM99,99,990.00'),
        'due_date', v_mstr,
        'academic_year', v_mstr,
        'payslip_number', v_ps_num,
        'institution_name', COALESCE(v_school_name, 'EduSHAMIIT')
    );

    FOREACH v_ch IN ARRAY COALESCE(p_channels, ARRAY['EMAIL', 'SMS'])
    LOOP
        v_ch := UPPER(TRIM(v_ch));
        v_enq := public.fn_mq_enqueue_messages(
            p_school_id,
            p_actor_id,
            jsonb_build_object(
                'channel', v_ch,
                'message_type', 'SALARY_NOTIFICATION',
                'source_module', 'STAFF_SALARY',
                'source_entity_id', COALESCE(v_pay.id, v_staff.id),
                'message_title', v_title,
                'email_subject', v_subj,
                'message_body', v_body,
                'html_body', CASE WHEN v_ch = 'EMAIL' THEN p_html_override ELSE NULL END,
                'schedule_mode', CASE WHEN p_schedule_at IS NOT NULL AND p_schedule_at > NOW() THEN 'SCHEDULED' ELSE 'INSTANT' END,
                'scheduled_at', p_schedule_at,
                'priority', 'HIGH',
                'dynamic_variables', v_vars,
                'metadata', jsonb_build_object('staff_id', v_staff.id, 'payout_id', v_pay.id, 'payslip_number', v_ps_num, 'month_str', v_mstr),
                'recipients', jsonb_build_array(jsonb_build_object(
                    'user_id', v_staff.id,
                    'full_name', v_staff.full_name,
                    'recipient_type', UPPER(COALESCE(v_staff.role, 'STAFF')),
                    'email', v_staff.email,
                    'phone', COALESCE(NULLIF(v_staff.phone, ''), NULLIF(v_staff.emergency_contact_phone, '')),
                    'department', COALESCE(v_staff.department, ''),
                    'teacher_name', v_staff.full_name
                ))
            )
        );
        v_total_queued := v_total_queued + COALESCE((v_enq->>'queued_count')::INT, 0);
        v_results := v_results || jsonb_build_object('channel', v_ch, 'result', v_enq);
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'queued_count', v_total_queued,
        'channels', v_results
    );
END;
$$;
