-- Migration 703: Complete DB-level column sorting for Device Health, Gateways,
-- Platform Dashboard & Lookups, Academic Sections/Subjects, Attendance/Leave, and Staff Salary grids.

-- ============================================================================
-- 1. Device Health Diagnostics: add device_type, location, issues_alerts + fix health_status DESC
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_list_device_health(
    p_school_id uuid,
    p_search text DEFAULT NULL::text,
    p_health_status text DEFAULT NULL::text,
    p_device_type text DEFAULT NULL::text,
    p_location text DEFAULT NULL::text,
    p_building_id uuid DEFAULT NULL::uuid,
    p_floor_id uuid DEFAULT NULL::uuid,
    p_room_id uuid DEFAULT NULL::uuid,
    p_group_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'health_status'::text,
    p_sort_dir text DEFAULT 'ASC'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_offset INT;
    v_total INT;
    v_devices JSONB;
    v_sort_col TEXT;
    v_sort_order TEXT;
    v_clean_search TEXT;
    v_clean_status TEXT;
    v_clean_type TEXT;
    v_clean_loc TEXT;
BEGIN
    v_offset := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 10));
    v_sort_col := LOWER(COALESCE(p_sort_by, 'health_status'));
    v_sort_order := UPPER(COALESCE(p_sort_dir, 'ASC'));
    IF v_sort_order NOT IN ('ASC', 'DESC') THEN
        v_sort_order := 'ASC';
    END IF;

    v_clean_search := NULLIF(TRIM(p_search), '');
    v_clean_status := NULLIF(TRIM(p_health_status), '');
    IF LOWER(v_clean_status) IN ('all', 'all health status') THEN
        v_clean_status := NULL;
    END IF;

    v_clean_type := NULLIF(TRIM(p_device_type), '');
    IF LOWER(v_clean_type) IN ('all', 'all device types') THEN
        v_clean_type := NULL;
    END IF;

    v_clean_loc := NULLIF(TRIM(p_location), '');
    IF LOWER(v_clean_loc) IN ('all', 'all locations') THEN
        v_clean_loc := NULL;
    END IF;

    SELECT COUNT(*)::INT INTO v_total
    FROM public.devices d
    LEFT JOIN public.device_types dt ON d.device_type_id = dt.id
    LEFT JOIN public.buildings b ON d.building_id = b.id
    LEFT JOIN public.building_floors f ON d.floor_id = f.id
    LEFT JOIN public.rooms r ON d.room_id = r.id
    WHERE d.school_id = p_school_id
      AND d.deleted_at IS NULL
      AND (v_clean_search IS NULL OR (
          d.device_name ILIKE '%' || v_clean_search || '%' OR
          d.device_code ILIKE '%' || v_clean_search || '%' OR
          COALESCE(d.notes, '') ILIKE '%' || v_clean_search || '%' OR
          COALESCE(b.name, '') ILIKE '%' || v_clean_search || '%' OR
          COALESCE(r.name, '') ILIKE '%' || v_clean_search || '%'
      ))
      AND (v_clean_status IS NULL OR LOWER(d.health_status) = LOWER(v_clean_status))
      AND (v_clean_type IS NULL OR (
          dt.name ILIKE '%' || v_clean_type || '%' OR
          d.device_name ILIKE '%' || v_clean_type || '%'
      ))
      AND (v_clean_loc IS NULL OR (
          COALESCE(b.name, '') ILIKE '%' || v_clean_loc || '%' OR
          COALESCE(r.name, '') ILIKE '%' || v_clean_loc || '%' OR
          COALESCE(d.notes, '') ILIKE '%' || v_clean_loc || '%'
      ))
      AND (p_building_id IS NULL OR d.building_id = p_building_id)
      AND (p_floor_id IS NULL OR d.floor_id = p_floor_id)
      AND (p_room_id IS NULL OR d.room_id = p_room_id)
      AND (p_group_id IS NULL OR EXISTS (
          SELECT 1 FROM public.device_group_members gm
          WHERE gm.group_id = p_group_id AND gm.device_id = d.id
      ));

    SELECT COALESCE(jsonb_agg(dev_row), '[]'::JSONB) INTO v_devices
    FROM (
        SELECT
            d.id::TEXT AS id,
            d.device_name,
            d.device_code,
            COALESCE(dt.name,
                CASE
                    WHEN d.device_name ILIKE '%ac%' OR d.device_name ILIKE '%hvac%' THEN 'AC / HVAC'
                    WHEN d.device_name ILIKE '%light%' THEN 'Lighting'
                    WHEN d.device_name ILIKE '%proj%' THEN 'Projector'
                    WHEN d.device_name ILIKE '%fan%' THEN 'Fan'
                    WHEN d.device_name ILIKE '%disp%' THEN 'Display'
                    WHEN d.device_name ILIKE '%door%' THEN 'Access Door'
                    WHEN d.device_name ILIKE '%cctv%' OR d.device_name ILIKE '%cam%' THEN 'CCTV'
                    ELSE 'Others'
                END
            ) AS device_type,
            COALESCE(
                NULLIF(TRIM(CONCAT(COALESCE(b.name, ''), CASE WHEN r.name IS NOT NULL THEN ' > ' || r.name ELSE '' END)), ''),
                NULLIF(d.notes, ''),
                'Campus Location'
            ) AS location_path,
            d.health_status,
            CASE
                WHEN d.health_status = 'offline' OR d.is_online = false THEN '-'
                ELSE concat(ROUND(COALESCE(d.uptime_pct, 99.5), 1), '%')
            END AS uptime,
            ROUND(COALESCE(d.uptime_pct, 99.5), 1) AS uptime_pct,
            to_char(COALESCE(d.last_heartbeat_at, now()), 'DD Mon YYYY, HH12:MI AM') AS last_seen,
            COALESCE(d.current_issue, '-') AS issues_alerts,
            COALESCE(d.response_latency_ms, 35) AS response_latency_ms,
            COALESCE(d.firmware_version, 'v2.4.1') AS firmware_version,
            (COALESCE(d.firmware_version, 'v2.4.1') < 'v2.5.0') AS has_firmware_update,
            CASE WHEN COALESCE(d.firmware_version, 'v2.4.1') < 'v2.5.0' THEN 'v2.5.0' ELSE COALESCE(d.firmware_version, 'v2.4.1') END AS latest_firmware_version,
            COALESCE(gw.gateway_name, 'Main Campus Core Gateway') AS gateway_name,
            COALESCE(d.is_online, true) AS is_online,
            d.building_id::TEXT AS building_id,
            d.floor_id::TEXT AS floor_id,
            d.room_id::TEXT AS room_id,
            b.name AS building_name,
            f.name AS floor_name,
            r.name AS room_name
        FROM public.devices d
        LEFT JOIN public.device_types dt ON d.device_type_id = dt.id
        LEFT JOIN public.buildings b ON d.building_id = b.id
        LEFT JOIN public.building_floors f ON d.floor_id = f.id
        LEFT JOIN public.rooms r ON d.room_id = r.id
        LEFT JOIN public.campus_iot_gateways gw ON d.gateway_id = gw.id
        WHERE d.school_id = p_school_id
          AND d.deleted_at IS NULL
          AND (v_clean_search IS NULL OR (
              d.device_name ILIKE '%' || v_clean_search || '%' OR
              d.device_code ILIKE '%' || v_clean_search || '%' OR
              COALESCE(d.notes, '') ILIKE '%' || v_clean_search || '%' OR
              COALESCE(b.name, '') ILIKE '%' || v_clean_search || '%' OR
              COALESCE(r.name, '') ILIKE '%' || v_clean_search || '%'
          ))
          AND (v_clean_status IS NULL OR LOWER(d.health_status) = LOWER(v_clean_status))
          AND (v_clean_type IS NULL OR (
              dt.name ILIKE '%' || v_clean_type || '%' OR
              d.device_name ILIKE '%' || v_clean_type || '%'
          ))
          AND (v_clean_loc IS NULL OR (
              COALESCE(b.name, '') ILIKE '%' || v_clean_loc || '%' OR
              COALESCE(r.name, '') ILIKE '%' || v_clean_loc || '%' OR
              COALESCE(d.notes, '') ILIKE '%' || v_clean_loc || '%'
          ))
          AND (p_building_id IS NULL OR d.building_id = p_building_id)
          AND (p_floor_id IS NULL OR d.floor_id = p_floor_id)
          AND (p_room_id IS NULL OR d.room_id = p_room_id)
          AND (p_group_id IS NULL OR EXISTS (
              SELECT 1 FROM public.device_group_members gm
              WHERE gm.group_id = p_group_id AND gm.device_id = d.id
          ))
        ORDER BY
            CASE WHEN v_sort_col = 'health_status' AND v_sort_order = 'ASC' THEN
                CASE LOWER(COALESCE(d.health_status, 'healthy')) WHEN 'critical' THEN 1 WHEN 'warning' THEN 2 WHEN 'offline' THEN 3 ELSE 4 END
            END ASC NULLS LAST,
            CASE WHEN v_sort_col = 'health_status' AND v_sort_order = 'DESC' THEN
                CASE LOWER(COALESCE(d.health_status, 'healthy')) WHEN 'critical' THEN 1 WHEN 'warning' THEN 2 WHEN 'offline' THEN 3 ELSE 4 END
            END DESC NULLS LAST,
            CASE WHEN v_sort_col = 'device_name' AND v_sort_order = 'ASC' THEN LOWER(COALESCE(d.device_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_col = 'device_name' AND v_sort_order = 'DESC' THEN LOWER(COALESCE(d.device_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_col = 'device_code' AND v_sort_order = 'ASC' THEN LOWER(COALESCE(d.device_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_col = 'device_code' AND v_sort_order = 'DESC' THEN LOWER(COALESCE(d.device_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_col = 'device_type' AND v_sort_order = 'ASC' THEN LOWER(COALESCE(dt.name,
                CASE
                    WHEN d.device_name ILIKE '%ac%' OR d.device_name ILIKE '%hvac%' THEN 'AC / HVAC'
                    WHEN d.device_name ILIKE '%light%' THEN 'Lighting'
                    WHEN d.device_name ILIKE '%proj%' THEN 'Projector'
                    WHEN d.device_name ILIKE '%fan%' THEN 'Fan'
                    WHEN d.device_name ILIKE '%disp%' THEN 'Display'
                    WHEN d.device_name ILIKE '%door%' THEN 'Access Door'
                    WHEN d.device_name ILIKE '%cctv%' OR d.device_name ILIKE '%cam%' THEN 'CCTV'
                    ELSE 'Others'
                END)) END ASC NULLS LAST,
            CASE WHEN v_sort_col = 'device_type' AND v_sort_order = 'DESC' THEN LOWER(COALESCE(dt.name,
                CASE
                    WHEN d.device_name ILIKE '%ac%' OR d.device_name ILIKE '%hvac%' THEN 'AC / HVAC'
                    WHEN d.device_name ILIKE '%light%' THEN 'Lighting'
                    WHEN d.device_name ILIKE '%proj%' THEN 'Projector'
                    WHEN d.device_name ILIKE '%fan%' THEN 'Fan'
                    WHEN d.device_name ILIKE '%disp%' THEN 'Display'
                    WHEN d.device_name ILIKE '%door%' THEN 'Access Door'
                    WHEN d.device_name ILIKE '%cctv%' OR d.device_name ILIKE '%cam%' THEN 'CCTV'
                    ELSE 'Others'
                END)) END DESC NULLS LAST,
            CASE WHEN v_sort_col IN ('location', 'location_path') AND v_sort_order = 'ASC' THEN LOWER(COALESCE(NULLIF(TRIM(CONCAT(COALESCE(b.name, ''), CASE WHEN r.name IS NOT NULL THEN ' > ' || r.name ELSE '' END)), ''), NULLIF(d.notes, ''), 'Campus Location')) END ASC NULLS LAST,
            CASE WHEN v_sort_col IN ('location', 'location_path') AND v_sort_order = 'DESC' THEN LOWER(COALESCE(NULLIF(TRIM(CONCAT(COALESCE(b.name, ''), CASE WHEN r.name IS NOT NULL THEN ' > ' || r.name ELSE '' END)), ''), NULLIF(d.notes, ''), 'Campus Location')) END DESC NULLS LAST,
            CASE WHEN v_sort_col = 'uptime_pct' AND v_sort_order = 'ASC' THEN COALESCE(d.uptime_pct, 99.5) END ASC NULLS LAST,
            CASE WHEN v_sort_col = 'uptime_pct' AND v_sort_order = 'DESC' THEN COALESCE(d.uptime_pct, 99.5) END DESC NULLS LAST,
            CASE WHEN v_sort_col = 'last_seen' AND v_sort_order = 'ASC' THEN COALESCE(d.last_heartbeat_at, d.updated_at, d.created_at) END ASC NULLS LAST,
            CASE WHEN v_sort_col = 'last_seen' AND v_sort_order = 'DESC' THEN COALESCE(d.last_heartbeat_at, d.updated_at, d.created_at) END DESC NULLS LAST,
            CASE WHEN v_sort_col IN ('issues_alerts', 'current_issue') AND v_sort_order = 'ASC' THEN LOWER(COALESCE(d.current_issue, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_col IN ('issues_alerts', 'current_issue') AND v_sort_order = 'DESC' THEN LOWER(COALESCE(d.current_issue, '')) END DESC NULLS LAST,
            d.device_name ASC, d.id ASC
        LIMIT COALESCE(p_page_size, 10)
        OFFSET v_offset
    ) dev_row;

    RETURN jsonb_build_object(
        'success', true,
        'total', COALESCE(v_total, 0),
        'page', COALESCE(p_page, 1),
        'page_size', COALESCE(p_page_size, 10),
        'devices', v_devices
    );
END;
$function$;

-- ============================================================================
-- 2. Campus IoT Gateways: add last_heartbeat chronological sort
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_list_campus_gateways(
    p_school_id uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_protocol text DEFAULT NULL::text,
    p_gateway_type text DEFAULT NULL::text,
    p_location text DEFAULT NULL::text,
    p_building_id uuid DEFAULT NULL::uuid,
    p_floor_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'gateway_name'::text,
    p_sort_dir text DEFAULT 'ASC'::text,
    p_limit integer DEFAULT 10,
    p_offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
  v_total INT := 0;
  v_gateways JSONB := '[]'::jsonb;
  v_result JSONB;
BEGIN
  SELECT COUNT(*)
  INTO v_total
  FROM public.campus_iot_gateways gw
  WHERE gw.school_id = p_school_id
    AND (p_search IS NULL OR p_search = '' OR
         gw.gateway_name ILIKE '%' || p_search || '%' OR
         gw.gateway_code ILIKE '%' || p_search || '%' OR
         gw.ip_address ILIKE '%' || p_search || '%' OR
         gw.location_path ILIKE '%' || p_search || '%')
    AND (p_status IS NULL OR p_status = 'All Status' OR gw.status = LOWER(p_status) OR (LOWER(p_status) = 'online' AND gw.is_online = true) OR (LOWER(p_status) = 'offline' AND gw.is_online = false))
    AND (p_protocol IS NULL OR p_protocol = 'All Protocols' OR gw.protocols ILIKE '%' || p_protocol || '%' OR gw.protocol ILIKE '%' || p_protocol || '%')
    AND (p_gateway_type IS NULL OR p_gateway_type = 'All Types' OR gw.gateway_type = p_gateway_type)
    AND (p_location IS NULL OR p_location = 'All Locations' OR gw.location_path ILIKE '%' || p_location || '%')
    AND (p_building_id IS NULL OR gw.building_id = p_building_id)
    AND (p_floor_id IS NULL OR gw.floor_id = p_floor_id);

  SELECT COALESCE(jsonb_agg(gw_row), '[]'::jsonb)
  INTO v_gateways
  FROM (
    SELECT
      gw.id,
      gw.gateway_code,
      gw.gateway_name,
      gw.gateway_type,
      gw.ip_address,
      gw.mac_address,
      COALESCE(gw.protocols, gw.protocol, 'MQTT, Modbus') AS protocols,
      COALESCE(gw.location_path, 'Main Block') AS location_path,
      gw.building_id,
      gw.floor_id,
      gw.room_id,
      COALESCE(gw.status, CASE WHEN gw.is_online THEN 'online' ELSE 'offline' END) AS status,
      COALESCE(gw.is_online, true) AS is_online,
      COALESCE(gw.connected_devices_count, 0) AS connected_devices_count,
      COALESCE(gw.cpu_usage_pct, 18.5) AS cpu_usage_pct,
      COALESCE(gw.memory_usage_pct, 42.0) AS memory_usage_pct,
      COALESCE(gw.temperature_celsius, 38.2) AS temperature_celsius,
      COALESCE(gw.uptime_display, '15 days, 08:36:21 (99.6%)') AS uptime_display,
      COALESCE(gw.firmware_version, 'v2.4.0') AS firmware_version,
      gw.firmware_update_available,
      COALESCE(gw.serial_number, 'SN-GW-2025-' || SUBSTRING(gw.gateway_code FROM 4)) AS serial_number,
      COALESCE(gw.model, 'EdgeRouter IoT X-400') AS model,
      COALESCE(gw.manufacturer, 'EduSHAMIIT Embedded') AS manufacturer,
      COALESCE(gw.hardware_version, 'HW-Rev3') AS hardware_version,
      TO_CHAR(COALESCE(gw.last_heartbeat_at, NOW()), 'DD Mon YYYY, HH:MI AM') AS last_heartbeat,
      gw.created_at
    FROM public.campus_iot_gateways gw
    WHERE gw.school_id = p_school_id
      AND (p_search IS NULL OR p_search = '' OR
           gw.gateway_name ILIKE '%' || p_search || '%' OR
           gw.gateway_code ILIKE '%' || p_search || '%' OR
           gw.ip_address ILIKE '%' || p_search || '%' OR
           gw.location_path ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR p_status = 'All Status' OR gw.status = LOWER(p_status) OR (LOWER(p_status) = 'online' AND gw.is_online = true) OR (LOWER(p_status) = 'offline' AND gw.is_online = false))
      AND (p_protocol IS NULL OR p_protocol = 'All Protocols' OR gw.protocols ILIKE '%' || p_protocol || '%' OR gw.protocol ILIKE '%' || p_protocol || '%')
      AND (p_gateway_type IS NULL OR p_gateway_type = 'All Types' OR gw.gateway_type = p_gateway_type)
      AND (p_location IS NULL OR p_location = 'All Locations' OR gw.location_path ILIKE '%' || p_location || '%')
      AND (p_building_id IS NULL OR gw.building_id = p_building_id)
      AND (p_floor_id IS NULL OR gw.floor_id = p_floor_id)
    ORDER BY
      CASE WHEN LOWER(COALESCE(p_sort_by, 'gateway_name')) = 'gateway_name' AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN LOWER(gw.gateway_name) END DESC NULLS LAST,
      CASE WHEN LOWER(COALESCE(p_sort_by, 'gateway_name')) = 'gateway_name' AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN LOWER(gw.gateway_name) END ASC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'gateway_code' AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN LOWER(COALESCE(gw.gateway_code, '')) END DESC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'gateway_code' AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN LOWER(COALESCE(gw.gateway_code, '')) END ASC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'location_path' AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN LOWER(COALESCE(gw.location_path, '')) END DESC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'location_path' AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN LOWER(COALESCE(gw.location_path, '')) END ASC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'protocols' AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN LOWER(COALESCE(gw.protocols, gw.protocol, '')) END DESC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'protocols' AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN LOWER(COALESCE(gw.protocols, gw.protocol, '')) END ASC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN LOWER(COALESCE(gw.status, CASE WHEN gw.is_online THEN 'online' ELSE 'offline' END)) END DESC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN LOWER(COALESCE(gw.status, CASE WHEN gw.is_online THEN 'online' ELSE 'offline' END)) END ASC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'connected_devices_count' AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN COALESCE(gw.connected_devices_count, 0) END DESC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) = 'connected_devices_count' AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN COALESCE(gw.connected_devices_count, 0) END ASC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) IN ('last_heartbeat', 'last_heartbeat_at') AND LOWER(COALESCE(p_sort_dir, 'asc')) = 'desc' THEN COALESCE(gw.last_heartbeat_at, gw.created_at) END DESC NULLS LAST,
      CASE WHEN LOWER(p_sort_by) IN ('last_heartbeat', 'last_heartbeat_at') AND LOWER(COALESCE(p_sort_dir, 'asc')) <> 'desc' THEN COALESCE(gw.last_heartbeat_at, gw.created_at) END ASC NULLS LAST,
      LOWER(gw.gateway_name) ASC, gw.id ASC
    LIMIT p_limit OFFSET p_offset
  ) gw_row;

  v_result := jsonb_build_object(
    'success', true,
    'total', v_total,
    'gateways', v_gateways
  );

  RETURN v_result;
END;
$function$;

-- ============================================================================
-- 3. Platform Dashboard Summary: add DB sorting on Top Schools Comparison
-- ============================================================================
DROP FUNCTION IF EXISTS public.fn_platform_get_dashboard_summary(integer, timestamp with time zone, timestamp with time zone);

CREATE OR REPLACE FUNCTION public.fn_platform_get_dashboard_summary(
    p_days integer DEFAULT 30,
    p_start_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_sort_by text DEFAULT 'students'::text,
    p_sort_order text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_start TIMESTAMPTZ := COALESCE(p_start_date, NOW() - make_interval(days => GREATEST(COALESCE(p_days, 30), 1)));
    v_end TIMESTAMPTZ := COALESCE(p_end_date, NOW());
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'students');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_order, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total_schools INT := 0;
    v_active_schools INT := 0;
    v_trial_schools INT := 0;
    v_suspended_schools INT := 0;
    v_inactive_schools INT := 0;
    v_grace_schools INT := 0;
    v_total_students INT := 0;
    v_total_teachers INT := 0;
    v_total_parents INT := 0;
    v_active_subs INT := 0;
    v_expiring_subs INT := 0;
    v_mrr NUMERIC := 0;
    v_arr NUMERIC := 0;
    v_pending_payments NUMERIC := 0;
    v_failed_payments NUMERIC := 0;
    v_pending_payments_count INT := 0;
    v_failed_payments_count INT := 0;
    v_storage_used_mb NUMERIC := 0;
    v_storage_quota_mb NUMERIC := 0;
    v_api_calls_period BIGINT := 0;
    v_api_errors_period BIGINT := 0;
    v_active_support_sessions INT := 0;
    v_open_tickets INT := 0;
    v_recent_registrations JSONB := '[]'::jsonb;
    v_recent_activity JSONB := '[]'::jsonb;
    v_growth_chart JSONB := '[]'::jsonb;
    v_revenue_chart JSONB := '[]'::jsonb;
    v_sub_breakdown JSONB := '[]'::jsonb;
    v_school_comparison JSONB := '[]'::jsonb;
    v_system_health JSONB := '[]'::jsonb;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE deleted_at IS NULL),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, 'active')) = 'active'),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) IN ('trial', 'pending')),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) = 'suspended'),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) IN ('inactive', 'expired', 'cancelled')),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) = 'grace_period')
    INTO v_total_schools, v_active_schools, v_trial_schools, v_suspended_schools, v_inactive_schools, v_grace_schools
    FROM public.schools;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student' AND COALESCE(status, 'Active') = 'Active'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher' AND COALESCE(status, 'Active') = 'Active'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'parent' AND COALESCE(status, 'Active') = 'Active')
    INTO v_total_students, v_total_teachers, v_total_parents
    FROM public.profiles p
    WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT
        COUNT(*) FILTER (WHERE ss.status = 'active'),
        COUNT(*) FILTER (WHERE ss.status IN ('active', 'trial', 'grace_period') AND ss.current_period_end BETWEEN NOW() AND NOW() + INTERVAL '30 days'),
        COALESCE(SUM(
            CASE
                WHEN ss.status = 'active' AND ss.billing_cycle = 'monthly' THEN COALESCE(sp.price_per_month, ss.unit_price, 0)
                WHEN ss.status = 'active' AND ss.billing_cycle = 'yearly' THEN COALESCE(sp.price_per_year, ss.unit_price, 0) / 12.0
                WHEN ss.status = 'active' THEN COALESCE(ss.unit_price, 0) / 12.0
                ELSE 0
            END
        ), 0),
        COALESCE(SUM(
            CASE
                WHEN ss.status = 'active' AND ss.billing_cycle = 'monthly' THEN COALESCE(sp.price_per_month, ss.unit_price, 0) * 12.0
                WHEN ss.status = 'active' AND ss.billing_cycle = 'yearly' THEN COALESCE(sp.price_per_year, ss.unit_price, 0)
                WHEN ss.status = 'active' THEN COALESCE(ss.unit_price, 0)
                ELSE 0
            END
        ), 0)
    INTO v_active_subs, v_expiring_subs, v_mrr, v_arr
    FROM public.school_subscriptions ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    SELECT
        COALESCE(SUM(total_amount) FILTER (WHERE status IN ('issued', 'overdue')), 0),
        COUNT(*) FILTER (WHERE status IN ('issued', 'overdue'))
    INTO v_pending_payments, v_pending_payments_count
    FROM public.subscription_invoices;

    SELECT
        COALESCE(SUM(amount) FILTER (WHERE status = 'failed'), 0),
        COUNT(*) FILTER (WHERE status = 'failed')
    INTO v_failed_payments, v_failed_payments_count
    FROM public.subscription_payments;

    SELECT
        COALESCE(SUM(file_storage_mb + db_size_mb), 0),
        GREATEST(COALESCE(SUM(quota_mb), 0), 1)
    INTO v_storage_used_mb, v_storage_quota_mb
    FROM public.school_storage_usage;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE status_code >= 500)
    INTO v_api_calls_period, v_api_errors_period
    FROM public.api_request_logs
    WHERE created_at BETWEEN v_start AND v_end;

    SELECT COUNT(*) INTO v_active_support_sessions
    FROM public.support_sessions
    WHERE status = 'active' AND (expires_at IS NULL OR expires_at > NOW());

    SELECT COUNT(*) INTO v_open_tickets
    FROM public.it_support_tickets
    WHERE status NOT IN ('Resolved', 'Closed');

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_recent_registrations
    FROM (
        SELECT s.id, s.name, s.school_code, s.subscription_status, s.subscription_tier, s.owner_email, s.created_at,
               (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student') AS students_count
        FROM public.schools s
        WHERE s.deleted_at IS NULL
        ORDER BY s.created_at DESC
        LIMIT 8
    ) t;

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_recent_activity
    FROM (
        SELECT id, actor_email, actor_name, actor_type, action, resource, resource_id, target_school_id, status, created_at
        FROM public.platform_audit_logs
        ORDER BY created_at DESC
        LIMIT 12
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.month_dt, 'Mon YY'),
        'schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND s.created_at <= m.month_dt + INTERVAL '1 month' - INTERVAL '1 second'),
        'new_schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND date_trunc('month', s.created_at) = m.month_dt),
        'students', (SELECT COUNT(*) FROM public.profiles p WHERE LOWER(p.role) = 'student' AND p.created_at <= m.month_dt + INTERVAL '1 month' - INTERVAL '1 second')
    ) ORDER BY m.month_dt), '[]'::jsonb)
    INTO v_growth_chart
    FROM generate_series(
        date_trunc('month', NOW()) - INTERVAL '5 months',
        date_trunc('month', NOW()),
        INTERVAL '1 month'
    ) AS m(month_dt);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.month_dt, 'Mon YY'),
        'revenue', COALESCE((
            SELECT SUM(sp.amount)
            FROM public.subscription_payments sp
            WHERE sp.status = 'captured' AND date_trunc('month', sp.created_at) = m.month_dt
        ), 0),
        'invoiced', COALESCE((
            SELECT SUM(si.total_amount)
            FROM public.subscription_invoices si
            WHERE si.status <> 'void' AND date_trunc('month', si.created_at) = m.month_dt
        ), 0)
    ) ORDER BY m.month_dt), '[]'::jsonb)
    INTO v_revenue_chart
    FROM generate_series(
        date_trunc('month', NOW()) - INTERVAL '5 months',
        date_trunc('month', NOW()),
        INTERVAL '1 month'
    ) AS m(month_dt);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'plan_code', COALESCE(ss.plan_code, 'unassigned'),
        'plan_name', COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, 'Custom'))),
        'count', cnt,
        'active_count', active_cnt
    )), '[]'::jsonb)
    INTO v_sub_breakdown
    FROM (
        SELECT plan_code, plan_id, COUNT(*) AS cnt, COUNT(*) FILTER (WHERE status = 'active') AS active_cnt
        FROM public.school_subscriptions
        GROUP BY plan_code, plan_id
    ) ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    WITH comp AS (
        SELECT s.id, s.name, s.school_code, s.subscription_status, s.subscription_tier,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'student') AS students,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'teacher') AS teachers,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'parent') AS parents,
               COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_mb
        FROM public.schools s
        LEFT JOIN public.profiles p ON p.school_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
        LEFT JOIN public.school_storage_usage su ON su.school_id = s.id
        WHERE s.deleted_at IS NULL
        GROUP BY s.id, s.name, s.school_code, s.subscription_status, s.subscription_tier, su.file_storage_mb, su.db_size_mb
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_school_comparison
    FROM (
        SELECT * FROM comp
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'school_code' THEN LOWER(COALESCE(school_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'school_code' THEN LOWER(COALESCE(school_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('status', 'subscription_status') THEN LOWER(COALESCE(subscription_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('status', 'subscription_status') THEN LOWER(COALESCE(subscription_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('plan', 'subscription_tier') THEN LOWER(COALESCE(subscription_tier, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('plan', 'subscription_tier') THEN LOWER(COALESCE(subscription_tier, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'students' THEN students END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'students' THEN students END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'teachers' THEN teachers END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'teachers' THEN teachers END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'parents' THEN parents END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'parents' THEN parents END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'storage_mb' THEN storage_mb END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'storage_mb' THEN storage_mb END DESC NULLS LAST,
            students DESC, name ASC
        LIMIT 10
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'service_name', isv.name,
        'status', isv.status,
        'uptime_percent', isv.uptime_percentage,
        'last_checked', isv.updated_at
    ) ORDER BY isv.name), '[]'::jsonb)
    INTO v_system_health
    FROM public.infra_services isv;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'total_schools', v_total_schools,
            'active_schools', v_active_schools,
            'trial_schools', v_trial_schools,
            'suspended_schools', v_suspended_schools,
            'inactive_schools', v_inactive_schools,
            'grace_schools', v_grace_schools,
            'total_students', v_total_students,
            'total_teachers', v_total_teachers,
            'total_parents', v_total_parents,
            'active_subscriptions', v_active_subs,
            'expiring_subscriptions', v_expiring_subs,
            'mrr', ROUND(v_mrr, 2),
            'arr', ROUND(v_arr, 2),
            'pending_payments_amount', ROUND(v_pending_payments, 2),
            'pending_payments_count', v_pending_payments_count,
            'failed_payments_amount', ROUND(v_failed_payments, 2),
            'failed_payments_count', v_failed_payments_count,
            'storage_used_mb', ROUND(v_storage_used_mb, 2),
            'storage_quota_mb', ROUND(v_storage_quota_mb, 2),
            'storage_utilization_pct', ROUND((v_storage_used_mb / v_storage_quota_mb) * 100.0, 1),
            'api_calls_period', v_api_calls_period,
            'api_errors_period', v_api_errors_period,
            'active_support_sessions', v_active_support_sessions,
            'open_tickets', v_open_tickets
        ),
        'recent_registrations', v_recent_registrations,
        'recent_activity', v_recent_activity,
        'growth_chart', v_growth_chart,
        'revenue_chart', v_revenue_chart,
        'subscription_breakdown', v_sub_breakdown,
        'school_comparison', v_school_comparison,
        'system_health', v_system_health,
        'filter_window', jsonb_build_object('start_date', v_start, 'end_date', v_end)
    );
END;
$function$;

-- ============================================================================
-- 4. Platform Lookups: add DB sorting on lookup values
-- ============================================================================
DROP FUNCTION IF EXISTS public.fn_platform_get_lookups(text, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_get_lookups(
    p_key_code text DEFAULT NULL::text,
    p_include_inactive boolean DEFAULT false,
    p_sort_by text DEFAULT 'sort_order'::text,
    p_sort_order text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT CASE
        WHEN p_key_code IS NOT NULL THEN
            COALESCE((
                SELECT jsonb_build_object(
                    'key_code', k.key_code,
                    'key_name', k.key_name,
                    'values', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'id', v.id,
                            'code', v.value_code,
                            'label', v.value_name,
                            'description', v.description,
                            'sort_order', v.sort_order,
                            'status', v.status,
                            'metadata', v.metadata
                        ) ORDER BY
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'code' THEN LOWER(COALESCE(v.value_code, '')) END ASC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'code' THEN LOWER(COALESCE(v.value_code, '')) END DESC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) IN ('label', 'value_name') THEN LOWER(COALESCE(v.value_name, '')) END ASC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) IN ('label', 'value_name') THEN LOWER(COALESCE(v.value_name, '')) END DESC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'status' THEN LOWER(COALESCE(v.status, '')) END ASC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'status' THEN LOWER(COALESCE(v.status, '')) END DESC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'sort_order' THEN COALESCE(v.sort_order, 10) END ASC NULLS LAST,
                            CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'sort_order' THEN COALESCE(v.sort_order, 10) END DESC NULLS LAST,
                            v.sort_order ASC, v.value_name ASC
                        )
                        FROM public.platform_lookup_values v
                        WHERE v.lookup_key_id = k.id
                          AND (p_include_inactive OR v.status = 'ACTIVE')
                    ), '[]'::jsonb)
                )
                FROM public.platform_lookup_keys k
                WHERE UPPER(k.key_code) = UPPER(TRIM(p_key_code))
                  AND (p_include_inactive OR k.status = 'ACTIVE')
                LIMIT 1
            ), jsonb_build_object('key_code', p_key_code, 'values', '[]'::jsonb))
        ELSE
            jsonb_build_object(
                'keys', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'id', k.id,
                        'key_code', k.key_code,
                        'key_name', k.key_name,
                        'description', k.description,
                        'status', k.status,
                        'values', COALESCE((
                            SELECT jsonb_agg(jsonb_build_object(
                                'id', v.id,
                                'code', v.value_code,
                                'label', v.value_name,
                                'description', v.description,
                                'sort_order', v.sort_order,
                                'status', v.status
                            ) ORDER BY
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'code' THEN LOWER(COALESCE(v.value_code, '')) END ASC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'code' THEN LOWER(COALESCE(v.value_code, '')) END DESC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) IN ('label', 'value_name') THEN LOWER(COALESCE(v.value_name, '')) END ASC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) IN ('label', 'value_name') THEN LOWER(COALESCE(v.value_name, '')) END DESC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'status' THEN LOWER(COALESCE(v.status, '')) END ASC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'status' THEN LOWER(COALESCE(v.status, '')) END DESC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'sort_order' THEN COALESCE(v.sort_order, 10) END ASC NULLS LAST,
                                CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' AND LOWER(COALESCE(p_sort_by, 'sort_order')) = 'sort_order' THEN COALESCE(v.sort_order, 10) END DESC NULLS LAST,
                                v.sort_order ASC, v.value_name ASC
                            )
                            FROM public.platform_lookup_values v
                            WHERE v.lookup_key_id = k.id
                              AND (p_include_inactive OR v.status = 'ACTIVE')
                        ), '[]'::jsonb)
                    ) ORDER BY k.key_code)
                    FROM public.platform_lookup_keys k
                    WHERE (p_include_inactive OR k.status = 'ACTIVE')
                ), '[]'::jsonb)
            )
    END;
$function$;

-- ============================================================================
-- 5. Academic Sections: add class_teacher and room/room_name sorting
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_academic_sections(
    p_school_id uuid,
    p_class_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT ''::text,
    p_academic_year character varying DEFAULT '2026-27'::character varying,
    p_status character varying DEFAULT 'ALL'::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by character varying DEFAULT 'name'::character varying,
    p_sort_order character varying DEFAULT 'ASC'::character varying,
    p_teacher_id uuid DEFAULT NULL::uuid,
    p_building character varying DEFAULT 'ALL'::character varying,
    p_floor character varying DEFAULT 'ALL'::character varying
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_total_count INT := 0;
    v_offset INT := (GREATEST(p_page, 1) - 1) * p_page_size;
    v_sections JSONB := '[]'::JSONB;
    v_sb TEXT := LOWER(COALESCE(p_sort_by, 'name'));
    v_sd TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    SELECT COUNT(*)
    INTO v_total_count
    FROM public.academic_sections s
    JOIN public.academic_classes c ON c.id = s.class_id
    LEFT JOIN public.academic_rooms r ON r.id = s.room_id AND r.deleted_at IS NULL
    WHERE s.school_id = p_school_id
      AND s.academic_year = p_academic_year
      AND (p_class_id IS NULL OR s.class_id = p_class_id)
      AND (
          (p_status = 'ALL' AND s.deleted_at IS NULL)
          OR (p_status = 'ARCHIVED' AND (UPPER(TRIM(s.status)) = 'ARCHIVED' OR s.deleted_at IS NOT NULL))
          OR (p_status != 'ALL' AND UPPER(TRIM(s.status)) = UPPER(TRIM(p_status)) AND s.deleted_at IS NULL)
      )
      AND (
          p_teacher_id IS NULL
          OR EXISTS (
              SELECT 1 FROM public.class_teacher_assignments cta
              WHERE cta.teacher_id = p_teacher_id
                AND (cta.section_id = s.id OR (cta.class_id = s.class_id AND cta.section_id IS NULL))
                AND cta.academic_year = p_academic_year
          )
          OR EXISTS (
              SELECT 1 FROM public.section_subject_teachers sst
              WHERE sst.section_id = s.id AND sst.teacher_id = p_teacher_id
          )
      )
      AND (
          p_building = 'ALL'
          OR (p_building = 'Unassigned' AND (s.room_id IS NULL OR r.building IS NULL OR TRIM(r.building) = '' OR TRIM(r.building) ILIKE 'Unassigned'))
          OR (r.building ILIKE p_building)
      )
      AND (
          p_floor = 'ALL'
          OR (p_floor = 'Unassigned' AND (s.room_id IS NULL OR r.floor IS NULL OR TRIM(r.floor) = ''))
          OR (r.floor ILIKE p_floor)
      )
      AND (
          p_search = ''
          OR s.name ILIKE '%' || p_search || '%'
          OR s.code ILIKE '%' || p_search || '%'
          OR c.name ILIKE '%' || p_search || '%'
          OR s.room_number ILIKE '%' || p_search || '%'
          OR r.name ILIKE '%' || p_search || '%'
          OR r.building ILIKE '%' || p_search || '%'
      );

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', s.id,
                'class_id', s.class_id,
                'class_name', s.class_name,
                'class_code', s.class_code,
                'name', s.name,
                'code', s.code,
                'capacity', s.capacity,
                'room_number', s.room_number,
                'room_id', s.room_id,
                'room_name', s.room_name,
                'building', s.building,
                'floor', s.floor,
                'academic_year', s.academic_year,
                'status', s.status,
                'students_count', (
                    SELECT COUNT(DISTINCT sca.student_id)
                    FROM public.student_class_assignments sca
                    WHERE sca.section_id = s.id AND sca.status = 'ACTIVE'
                ),
                'class_teacher', (
                    SELECT jsonb_build_object(
                        'id', p.id,
                        'name', p.full_name,
                        'full_name', p.full_name,
                        'email', p.email,
                        'employee_id', p.employee_id,
                        'department', p.department,
                        'avatar_url', p.avatar_url
                    )
                    FROM public.class_teacher_assignments cta
                    JOIN public.profiles p ON p.id = cta.teacher_id
                    WHERE (cta.section_id = s.id OR (cta.class_id = s.class_id AND cta.section_id IS NULL AND cta.is_primary = TRUE))
                      AND cta.academic_year = p_academic_year
                    ORDER BY (cta.section_id = s.id) DESC
                    LIMIT 1
                ),
                'section_teacher', (
                    SELECT jsonb_build_object(
                        'id', p.id,
                        'name', p.full_name,
                        'full_name', p.full_name,
                        'email', p.email,
                        'employee_id', p.employee_id,
                        'department', p.department,
                        'avatar_url', p.avatar_url
                    )
                    FROM public.class_teacher_assignments cta
                    JOIN public.profiles p ON p.id = cta.teacher_id
                    WHERE (cta.section_id = s.id OR (cta.class_id = s.class_id AND cta.section_id IS NULL AND cta.is_primary = TRUE))
                      AND cta.academic_year = p_academic_year
                    ORDER BY (cta.section_id = s.id) DESC
                    LIMIT 1
                ),
                'created_at', s.created_at,
                'updated_at', s.updated_at
            )
        ),
        '[]'::JSONB
    ) INTO v_sections
    FROM (
        SELECT
            s.*,
            c.name as class_name,
            c.code as class_code,
            r.name as room_name,
            r.building as building,
            r.floor as floor
        FROM public.academic_sections s
        JOIN public.academic_classes c ON c.id = s.class_id
        LEFT JOIN public.academic_rooms r ON r.id = s.room_id AND r.deleted_at IS NULL
        WHERE s.school_id = p_school_id
          AND s.academic_year = p_academic_year
          AND (p_class_id IS NULL OR s.class_id = p_class_id)
          AND (
              (p_status = 'ALL' AND s.deleted_at IS NULL)
              OR (p_status = 'ARCHIVED' AND (UPPER(TRIM(s.status)) = 'ARCHIVED' OR s.deleted_at IS NOT NULL))
              OR (p_status != 'ALL' AND UPPER(TRIM(s.status)) = UPPER(TRIM(p_status)) AND s.deleted_at IS NULL)
          )
          AND (
              p_teacher_id IS NULL
              OR EXISTS (
                  SELECT 1 FROM public.class_teacher_assignments cta
                  WHERE cta.teacher_id = p_teacher_id
                    AND (cta.section_id = s.id OR (cta.class_id = s.class_id AND cta.section_id IS NULL))
                    AND cta.academic_year = p_academic_year
              )
              OR EXISTS (
                  SELECT 1 FROM public.section_subject_teachers sst
                  WHERE sst.section_id = s.id AND sst.teacher_id = p_teacher_id
              )
          )
          AND (
              p_building = 'ALL'
              OR (p_building = 'Unassigned' AND (s.room_id IS NULL OR r.building IS NULL OR TRIM(r.building) = '' OR TRIM(r.building) ILIKE 'Unassigned'))
              OR (r.building ILIKE p_building)
          )
          AND (
              p_floor = 'ALL'
              OR (p_floor = 'Unassigned' AND (s.room_id IS NULL OR r.floor IS NULL OR TRIM(r.floor) = ''))
              OR (r.floor ILIKE p_floor)
          )
          AND (
              p_search = ''
              OR s.name ILIKE '%' || p_search || '%'
              OR s.code ILIKE '%' || p_search || '%'
              OR c.name ILIKE '%' || p_search || '%'
              OR s.room_number ILIKE '%' || p_search || '%'
              OR r.name ILIKE '%' || p_search || '%'
              OR r.building ILIKE '%' || p_search || '%'
          )
        ORDER BY
            CASE WHEN v_sb = 'name' AND v_sd = 'ASC' THEN LOWER(s.name) END ASC NULLS LAST,
            CASE WHEN v_sb = 'name' AND v_sd = 'DESC' THEN LOWER(s.name) END DESC NULLS LAST,
            CASE WHEN v_sb = 'code' AND v_sd = 'ASC' THEN LOWER(COALESCE(s.code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'code' AND v_sd = 'DESC' THEN LOWER(COALESCE(s.code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'class_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(c.name, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'class_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(c.name, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'capacity' AND v_sd = 'ASC' THEN s.capacity END ASC NULLS LAST,
            CASE WHEN v_sb = 'capacity' AND v_sd = 'DESC' THEN s.capacity END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(s.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(s.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'students_count' AND v_sd = 'ASC' THEN (
                SELECT COUNT(DISTINCT sca.student_id)
                FROM public.student_class_assignments sca
                WHERE sca.section_id = s.id AND sca.status = 'ACTIVE'
            ) END ASC NULLS LAST,
            CASE WHEN v_sb = 'students_count' AND v_sd = 'DESC' THEN (
                SELECT COUNT(DISTINCT sca.student_id)
                FROM public.student_class_assignments sca
                WHERE sca.section_id = s.id AND sca.status = 'ACTIVE'
            ) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('class_teacher', 'teacher_name') AND v_sd = 'ASC' THEN (
                SELECT LOWER(COALESCE(p.full_name, ''))
                FROM public.class_teacher_assignments cta
                JOIN public.profiles p ON p.id = cta.teacher_id
                WHERE (cta.section_id = s.id OR (cta.class_id = s.class_id AND cta.section_id IS NULL AND cta.is_primary = TRUE))
                  AND cta.academic_year = p_academic_year
                ORDER BY (cta.section_id = s.id) DESC
                LIMIT 1
            ) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('class_teacher', 'teacher_name') AND v_sd = 'DESC' THEN (
                SELECT LOWER(COALESCE(p.full_name, ''))
                FROM public.class_teacher_assignments cta
                JOIN public.profiles p ON p.id = cta.teacher_id
                WHERE (cta.section_id = s.id OR (cta.class_id = s.class_id AND cta.section_id IS NULL AND cta.is_primary = TRUE))
                  AND cta.academic_year = p_academic_year
                ORDER BY (cta.section_id = s.id) DESC
                LIMIT 1
            ) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('room', 'room_name', 'room_number') AND v_sd = 'ASC' THEN LOWER(COALESCE(NULLIF(r.name, ''), NULLIF(s.room_number, ''), '')) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('room', 'room_name', 'room_number') AND v_sd = 'DESC' THEN LOWER(COALESCE(NULLIF(r.name, ''), NULLIF(s.room_number, ''), '')) END DESC NULLS LAST,
            c.display_order ASC, s.name ASC, s.id ASC
        LIMIT p_page_size
        OFFSET v_offset
    ) s;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'sections', v_sections,
            'total_count', v_total_count,
            'page', p_page,
            'page_size', p_page_size,
            'total_pages', CEIL(v_total_count::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)::INT
        )
    );
END;
$function$;

-- ============================================================================
-- 6. Academic Subjects: add classes_count, assigned_sections_count, teachers_count, is_optional
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_academic_subjects(
    p_school_id uuid,
    p_search text DEFAULT ''::text,
    p_type character varying DEFAULT 'ALL'::character varying,
    p_status character varying DEFAULT 'ALL'::character varying,
    p_class_id uuid DEFAULT NULL::uuid,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by character varying DEFAULT 'name'::character varying,
    p_sort_order character varying DEFAULT 'ASC'::character varying,
    p_teacher_id uuid DEFAULT NULL::uuid,
    p_academic_year character varying DEFAULT '2026-27'::character varying
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_subjects JSONB;
    v_total_count INT := 0;
    v_offset INT := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);
    v_sb TEXT := LOWER(COALESCE(p_sort_by, 'name'));
    v_sd TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    SELECT COUNT(*) INTO v_total_count
    FROM public.academic_subjects s
    WHERE s.school_id = p_school_id
      AND (
          (p_status = 'ALL' AND s.deleted_at IS NULL)
          OR (p_status = 'ARCHIVED' AND (UPPER(TRIM(s.status)) = 'ARCHIVED' OR s.deleted_at IS NOT NULL))
          OR (p_status != 'ALL' AND UPPER(TRIM(s.status)) = UPPER(TRIM(p_status)) AND s.deleted_at IS NULL)
      )
      AND (
          p_type = 'ALL'
          OR p_type = ''
          OR UPPER(TRIM(s.type)) = UPPER(TRIM(p_type))
          OR (p_type ILIKE '%core%' AND s.type ILIKE '%core%')
          OR ((p_type ILIKE '%elec%' OR p_type ILIKE '%opt%') AND (s.type ILIKE '%elec%' OR s.type ILIKE '%opt%'))
          OR ((p_type ILIKE '%prac%' OR p_type ILIKE '%lab%') AND (s.type ILIKE '%prac%' OR s.type ILIKE '%lab%'))
          OR (p_type ILIKE '%lang%' AND s.type ILIKE '%lang%')
      )
      AND (
          p_class_id IS NULL
          OR EXISTS (
              SELECT 1 FROM public.class_subject_assignments csa
              JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
              WHERE csa.subject_id = s.id
                AND csa.class_id = p_class_id
                AND csa.school_id = p_school_id
                AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                AND (p_academic_year IS NULL OR p_academic_year = '' OR c.academic_year = p_academic_year)
          )
      )
      AND (
          p_teacher_id IS NULL
          OR EXISTS (
              SELECT 1 FROM public.section_subject_teachers sst
              WHERE sst.subject_id = s.id
                AND sst.teacher_id = p_teacher_id
                AND sst.status = 'ACTIVE'
                AND (p_academic_year IS NULL OR p_academic_year = '' OR sst.academic_year = p_academic_year)
          )
          OR EXISTS (
              SELECT 1 FROM public.class_teacher_assignments cta
              JOIN public.class_subject_assignments csa ON csa.class_id = cta.class_id
              WHERE csa.subject_id = s.id
                AND cta.teacher_id = p_teacher_id
                AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
          )
      )
      AND (
          p_search = ''
          OR s.name ILIKE '%' || p_search || '%'
          OR s.code ILIKE '%' || p_search || '%'
          OR s.type ILIKE '%' || p_search || '%'
      );

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', s_item.id,
                'name', s_item.name,
                'code', s_item.code,
                'type', s_item.type,
                'description', s_item.description,
                'periods_per_week', s_item.periods_per_week,
                'color', s_item.color,
                'icon', s_item.icon,
                'status', s_item.status,
                'is_optional', COALESCE(s_item.is_optional, (s_item.type ILIKE '%elec%' OR s_item.type ILIKE '%opt%')),
                'classes_count', (
                    SELECT COUNT(DISTINCT csa.class_id)
                    FROM public.class_subject_assignments csa
                    JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
                    WHERE csa.subject_id = s_item.id
                      AND csa.school_id = p_school_id
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR c.academic_year = p_academic_year)
                ),
                'assigned_sections_count', (
                    SELECT COUNT(DISTINCT csa.section_id)
                    FROM public.class_subject_assignments csa
                    JOIN public.academic_sections sec ON sec.id = csa.section_id AND sec.deleted_at IS NULL
                    WHERE csa.subject_id = s_item.id
                      AND csa.school_id = p_school_id
                      AND csa.section_id IS NOT NULL
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR sec.academic_year = p_academic_year)
                ),
                'teachers_count', (
                    SELECT COUNT(DISTINCT sst.teacher_id)
                    FROM public.section_subject_teachers sst
                    WHERE sst.subject_id = s_item.id
                      AND sst.school_id = p_school_id
                      AND sst.status = 'ACTIVE'
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR sst.academic_year = p_academic_year)
                ),
                'assigned_classes', (
                    SELECT COALESCE(
                        jsonb_agg(
                            DISTINCT jsonb_build_object(
                                'class_id', c.id,
                                'class_name', c.name,
                                'class_code', c.code
                            )
                        ),
                        '[]'::JSONB
                    )
                    FROM public.class_subject_assignments csa2
                    JOIN public.academic_classes c ON c.id = csa2.class_id
                    WHERE csa2.subject_id = s_item.id
                      AND c.deleted_at IS NULL
                      AND csa2.school_id = p_school_id
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR csa2.academic_year = p_academic_year)
                      AND (p_academic_year IS NULL OR p_academic_year = '' OR c.academic_year = p_academic_year)
                ),
                'created_at', s_item.created_at,
                'updated_at', s_item.updated_at
            )
        ),
        '[]'::JSONB
    ) INTO v_subjects
    FROM (
        SELECT s.*
        FROM public.academic_subjects s
        WHERE s.school_id = p_school_id
          AND (
              (p_status = 'ALL' AND s.deleted_at IS NULL)
              OR (p_status = 'ARCHIVED' AND (UPPER(TRIM(s.status)) = 'ARCHIVED' OR s.deleted_at IS NOT NULL))
              OR (p_status != 'ALL' AND UPPER(TRIM(s.status)) = UPPER(TRIM(p_status)) AND s.deleted_at IS NULL)
          )
          AND (
              p_type = 'ALL'
              OR p_type = ''
              OR UPPER(TRIM(s.type)) = UPPER(TRIM(p_type))
              OR (p_type ILIKE '%core%' AND s.type ILIKE '%core%')
              OR ((p_type ILIKE '%elec%' OR p_type ILIKE '%opt%') AND (s.type ILIKE '%elec%' OR s.type ILIKE '%opt%'))
              OR ((p_type ILIKE '%prac%' OR p_type ILIKE '%lab%') AND (s.type ILIKE '%prac%' OR s.type ILIKE '%lab%'))
              OR (p_type ILIKE '%lang%' AND s.type ILIKE '%lang%')
          )
          AND (
              p_class_id IS NULL
              OR EXISTS (
                  SELECT 1 FROM public.class_subject_assignments csa
                  JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
                  WHERE csa.subject_id = s.id
                    AND csa.class_id = p_class_id
                    AND csa.school_id = p_school_id
                    AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                    AND (p_academic_year IS NULL OR p_academic_year = '' OR c.academic_year = p_academic_year)
              )
          )
          AND (
              p_teacher_id IS NULL
              OR EXISTS (
                  SELECT 1 FROM public.section_subject_teachers sst
                  WHERE sst.subject_id = s.id
                    AND sst.teacher_id = p_teacher_id
                    AND sst.status = 'ACTIVE'
                    AND (p_academic_year IS NULL OR p_academic_year = '' OR sst.academic_year = p_academic_year)
              )
              OR EXISTS (
                  SELECT 1 FROM public.class_teacher_assignments cta
                  JOIN public.class_subject_assignments csa ON csa.class_id = cta.class_id
                  WHERE csa.subject_id = s.id
                    AND cta.teacher_id = p_teacher_id
                    AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
              )
          )
          AND (
              p_search = ''
              OR s.name ILIKE '%' || p_search || '%'
              OR s.code ILIKE '%' || p_search || '%'
              OR s.type ILIKE '%' || p_search || '%'
          )
        ORDER BY
            CASE WHEN v_sb = 'name' AND v_sd = 'ASC' THEN LOWER(s.name) END ASC NULLS LAST,
            CASE WHEN v_sb = 'name' AND v_sd = 'DESC' THEN LOWER(s.name) END DESC NULLS LAST,
            CASE WHEN v_sb = 'code' AND v_sd = 'ASC' THEN LOWER(COALESCE(s.code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'code' AND v_sd = 'DESC' THEN LOWER(COALESCE(s.code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'type' AND v_sd = 'ASC' THEN LOWER(COALESCE(s.type, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'type' AND v_sd = 'DESC' THEN LOWER(COALESCE(s.type, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(s.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(s.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'classes_count' AND v_sd = 'ASC' THEN (
                SELECT COUNT(DISTINCT csa.class_id)
                FROM public.class_subject_assignments csa
                JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
                WHERE csa.subject_id = s.id AND csa.school_id = p_school_id
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR c.academic_year = p_academic_year)
            ) END ASC NULLS LAST,
            CASE WHEN v_sb = 'classes_count' AND v_sd = 'DESC' THEN (
                SELECT COUNT(DISTINCT csa.class_id)
                FROM public.class_subject_assignments csa
                JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
                WHERE csa.subject_id = s.id AND csa.school_id = p_school_id
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR c.academic_year = p_academic_year)
            ) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('assigned_sections_count', 'sections_count') AND v_sd = 'ASC' THEN (
                SELECT COUNT(DISTINCT csa.section_id)
                FROM public.class_subject_assignments csa
                JOIN public.academic_sections sec ON sec.id = csa.section_id AND sec.deleted_at IS NULL
                WHERE csa.subject_id = s.id AND csa.school_id = p_school_id AND csa.section_id IS NOT NULL
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR sec.academic_year = p_academic_year)
            ) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('assigned_sections_count', 'sections_count') AND v_sd = 'DESC' THEN (
                SELECT COUNT(DISTINCT csa.section_id)
                FROM public.class_subject_assignments csa
                JOIN public.academic_sections sec ON sec.id = csa.section_id AND sec.deleted_at IS NULL
                WHERE csa.subject_id = s.id AND csa.school_id = p_school_id AND csa.section_id IS NOT NULL
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR csa.academic_year = p_academic_year)
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR sec.academic_year = p_academic_year)
            ) END DESC NULLS LAST,
            CASE WHEN v_sb = 'teachers_count' AND v_sd = 'ASC' THEN (
                SELECT COUNT(DISTINCT sst.teacher_id)
                FROM public.section_subject_teachers sst
                WHERE sst.subject_id = s.id AND sst.school_id = p_school_id AND sst.status = 'ACTIVE'
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR sst.academic_year = p_academic_year)
            ) END ASC NULLS LAST,
            CASE WHEN v_sb = 'teachers_count' AND v_sd = 'DESC' THEN (
                SELECT COUNT(DISTINCT sst.teacher_id)
                FROM public.section_subject_teachers sst
                WHERE sst.subject_id = s.id AND sst.school_id = p_school_id AND sst.status = 'ACTIVE'
                  AND (p_academic_year IS NULL OR p_academic_year = '' OR sst.academic_year = p_academic_year)
            ) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('is_optional', 'requirement') AND v_sd = 'ASC' THEN COALESCE(s.is_optional, (s.type ILIKE '%elec%' OR s.type ILIKE '%opt%')) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('is_optional', 'requirement') AND v_sd = 'DESC' THEN COALESCE(s.is_optional, (s.type ILIKE '%elec%' OR s.type ILIKE '%opt%')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN s.created_at END ASC NULLS LAST,
            CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN s.created_at END DESC NULLS LAST,
            CASE WHEN v_sb IN ('updated_at', 'last_updated') AND v_sd = 'ASC' THEN COALESCE(s.updated_at, s.created_at) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('updated_at', 'last_updated') AND v_sd = 'DESC' THEN COALESCE(s.updated_at, s.created_at) END DESC NULLS LAST,
            s.created_at DESC, s.id ASC
        LIMIT p_page_size
        OFFSET v_offset
    ) s_item;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'subjects', v_subjects,
            'total_count', v_total_count,
            'page', p_page,
            'page_size', p_page_size,
            'total_pages', CEIL(v_total_count::NUMERIC / GREATEST(p_page_size, 1))::INT
        )
    );
END;
$function$;

-- ============================================================================
-- 7. Attendance Correction Requests: add change + reason sorting
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_attendance_correction_requests(
    p_school_id uuid,
    p_status text DEFAULT 'ALL'::text,
    p_class_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT ''::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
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
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(f.request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(f.request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'student_name' THEN LOWER(COALESCE(f.student_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'student_name' THEN LOWER(COALESCE(f.student_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(f.class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(f.class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('change', 'requested_status') THEN LOWER(COALESCE(f.current_status, '') || '->' || COALESCE(f.requested_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('change', 'requested_status') THEN LOWER(COALESCE(f.current_status, '') || '->' || COALESCE(f.requested_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'reason' THEN LOWER(COALESCE(f.reason, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'reason' THEN LOWER(COALESCE(f.reason, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(f.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(f.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'attendance_date' THEN f.attendance_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'attendance_date' THEN f.attendance_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN f.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN f.created_at END DESC NULLS LAST,
            CASE WHEN UPPER(f.status) = 'PENDING' THEN 0 ELSE 1 END ASC, f.created_at DESC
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
$function$;

-- ============================================================================
-- 8. Staff Leave Requests: add end_date and remarks sorting
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_leave_dashboard_and_requests(
    p_school_id uuid,
    p_user_id uuid,
    p_user_type character varying DEFAULT 'ALL'::character varying,
    p_department character varying DEFAULT 'ALL'::character varying,
    p_status character varying DEFAULT 'ALL'::character varying,
    p_leave_type character varying DEFAULT 'ALL'::character varying,
    p_search character varying DEFAULT ''::character varying,
    p_from_date date DEFAULT NULL::date,
    p_to_date date DEFAULT NULL::date,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_manager_id uuid DEFAULT NULL::uuid,
    p_academic_year character varying DEFAULT NULL::character varying,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_user_role VARCHAR;
    v_kpi JSONB;
    v_requests JSONB;
    v_balance_summary JSONB;
    v_upcoming JSONB;
    v_total_requests INT := 0;
    v_offset INT;
    v_search_pattern TEXT;
    v_acad_year VARCHAR;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := public.fn_resolve_academic_year(CURRENT_DATE, p_school_id);
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', v_acad_year,
                'kpi', '{}'::jsonb, 'balance_summary', '[]'::jsonb, 'requests', '[]'::jsonb, 'upcoming_leaves', '[]'::jsonb,
                'page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1,
                'pagination', jsonb_build_object('page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1)
            )
        );
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';
    SELECT LOWER(COALESCE(role, 'staff')) INTO v_user_role FROM public.profiles WHERE id = p_user_id LIMIT 1;

    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved'),
        'pending_requests', COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending'),
        'rejected_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'rejected'),
        'cancelled_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'cancelled'),
        'approved_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'pending_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'rejected_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'rejected')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'cancelled_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'cancelled')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1)
    )
    INTO v_kpi
    FROM public.leave_applications la
    JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
    WHERE la.school_id = p_school_id
      AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
      AND (p_user_type = 'ALL' OR UPPER(COALESCE(la.applicant_role, p.role)) = UPPER(p_user_type))
      AND (p_department = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
      AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id);

    SELECT COALESCE(jsonb_agg(b), '[]'::jsonb)
    INTO v_balance_summary
    FROM (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id AS leave_type_id, lt.name AS leave_type_name, lt.code AS leave_type_code,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex, lt.applicable_roles, v_acad_year AS academic_year,
            COALESCE(lb.allocated_days, lt.annual_entitlement, 12.0) AS allocated_days,
            COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'approved'), lb.used_days, 0.0) AS used_days,
            COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'pending'), lb.pending_days, 0.0) AS pending_days,
            GREATEST(0.0, (COALESCE(lb.allocated_days, lt.annual_entitlement, 12.0) + COALESCE(lb.carried_forward_days, 0.0)) - COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'approved'), lb.used_days, 0.0) - COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'pending'), lb.pending_days, 0.0)) AS available_days
        FROM public.leave_types lt
        LEFT JOIN public.leave_balances lb ON lb.leave_type_id = lt.id AND lb.user_id = p_user_id AND lb.school_id = p_school_id AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        WHERE lt.is_active = TRUE AND (lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND (lt.applicable_roles IS NULL OR array_length(lt.applicable_roles, 1) IS NULL OR array_length(lt.applicable_roles, 1) = 0 OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)) OR v_user_role = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)) OR (v_user_role IN ('super_admin', 'admin', 'director', 'principal', 'hr') AND 'staff' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))))
        ORDER BY LOWER(lt.code), (lt.school_id = p_school_id) DESC, lt.name ASC
    ) b;

    WITH filtered AS (
        SELECT
            la.id, la.request_code, la.applicant_id, p.full_name AS applicant_name, p.avatar_url,
            COALESCE(p.employee_id, SUBSTRING(p.id::TEXT FROM 1 FOR 8)) AS employee_id,
            COALESCE(p.department, 'General') AS department,
            COALESCE(la.applicant_role, p.role) AS applicant_role, COALESCE(la.applicant_role, p.role) AS role,
            la.leave_type_id, COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex, COALESCE(lt.color_hex, '#4F46E5') AS leave_type_color,
            la.start_date, la.end_date,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS billable_days,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS days_count,
            la.duration_days, la.half_day_type, la.reason, la.status, la.attachment_url, la.contact_number,
            la.created_at, la.applied_at, la.approved_at, la.remarks, ap.full_name AS approved_by_name
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        WHERE la.school_id = p_school_id
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
          AND (p_user_type = 'ALL' OR UPPER(COALESCE(la.applicant_role, p.role)) = UPPER(p_user_type))
          AND (p_department = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
          AND (p_status = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (p_leave_type = 'ALL' OR UPPER(la.leave_type) = UPPER(p_leave_type) OR (la.leave_type_id IS NOT NULL AND la.leave_type_id::TEXT = p_leave_type))
          AND (p_from_date IS NULL OR la.start_date >= p_from_date)
          AND (p_to_date IS NULL OR la.end_date <= p_to_date)
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id)
          AND (p_search IS NULL OR TRIM(p_search) = '' OR LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.employee_id, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern)
    ),
    paged AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(applicant_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(applicant_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'department' THEN LOWER(COALESCE(department, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'department' THEN LOWER(COALESCE(department, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'end_date' THEN end_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'end_date' THEN end_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('remarks', 'reason') THEN LOWER(COALESCE(NULLIF(remarks, ''), reason, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('remarks', 'reason') THEN LOWER(COALESCE(NULLIF(remarks, ''), reason, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered),
        COALESCE((SELECT jsonb_agg(row_to_json(pg)) FROM paged pg), '[]'::jsonb)
    INTO v_total_requests, v_requests;

    SELECT COALESCE(jsonb_agg(u), '[]'::jsonb)
    INTO v_upcoming
    FROM (
        SELECT
            la.id, la.applicant_id, p.full_name AS employee_name, p.full_name AS applicant_name, p.avatar_url,
            COALESCE(p.employee_id, SUBSTRING(p.id::TEXT FROM 1 FOR 8)) AS employee_id, COALESCE(p.department, 'General') AS department,
            COALESCE(lt.name, la.leave_type) AS leave_type, COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            la.start_date, la.end_date,
            CASE
                WHEN la.start_date = la.end_date THEN TO_CHAR(la.start_date, 'DD Mon')
                WHEN TO_CHAR(la.start_date, 'Mon') = TO_CHAR(la.end_date, 'Mon') THEN TO_CHAR(la.start_date, 'DD') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
                ELSE TO_CHAR(la.start_date, 'DD Mon') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
            END AS date_range_formatted,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS billable_days, la.status
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1
        ) lt ON TRUE
        WHERE la.school_id = p_school_id AND LOWER(la.status) = 'approved' AND la.start_date >= CURRENT_DATE AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id)
        ORDER BY la.start_date ASC
        LIMIT 10
    ) u;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', v_acad_year,
            'kpi', COALESCE(v_kpi, '{}'::jsonb),
            'balance_summary', COALESCE(v_balance_summary, '[]'::jsonb),
            'requests', COALESCE(v_requests, '[]'::jsonb),
            'upcoming_leaves', COALESCE(v_upcoming, '[]'::jsonb),
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_count', v_total_requests,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)),
            'pagination', jsonb_build_object('page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', v_total_requests, 'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)))
        )
    );
END;
$function$;

-- ============================================================================
-- 9. Student Leave Dashboard: add reason sorting
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_student_leave_dashboard(
    p_school_id uuid,
    p_class_filter character varying DEFAULT 'ALL'::character varying,
    p_section_filter character varying DEFAULT 'ALL'::character varying,
    p_status character varying DEFAULT 'ALL'::character varying,
    p_leave_type character varying DEFAULT 'ALL'::character varying,
    p_search character varying DEFAULT ''::character varying,
    p_from_date date DEFAULT NULL::date,
    p_to_date date DEFAULT NULL::date,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_academic_year character varying DEFAULT NULL::character varying,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_acad_year VARCHAR;
    v_offset INT;
    v_search_pattern TEXT;
    v_kpi JSONB;
    v_requests JSONB;
    v_class_breakdown JSONB;
    v_upcoming JSONB;
    v_available_classes JSONB;
    v_available_sections JSONB;
    v_total_requests INT := 0;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := NULL;
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', public.fn_resolve_academic_year(CURRENT_DATE, NULL),
                'kpi', '{}'::jsonb, 'requests', '[]'::jsonb, 'class_breakdown', '[]'::jsonb, 'upcoming_leaves', '[]'::jsonb,
                'available_classes', '[]'::jsonb, 'available_sections', '[]'::jsonb,
                'page', 1, 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1
            )
        );
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    WITH student_apps AS (
        SELECT
            la.id, la.applicant_id, la.status, la.start_date, la.end_date,
            COALESCE(ac.id::TEXT, '') AS class_id_str,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS resolved_class_name,
            COALESCE(asec.id::TEXT, '') AS section_id_str,
            COALESCE(asec.name, '—') AS resolved_section_name
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id, sca.section_id, sca.roll_number FROM public.student_class_assignments sca
            WHERE sca.student_id = p.id AND sca.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
    ),
    scoped_apps AS (
        SELECT * FROM student_apps sa
        WHERE (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL' OR sa.class_id_str = p_class_filter OR LOWER(sa.resolved_class_name) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL' OR sa.section_id_str = p_section_filter OR LOWER(sa.resolved_section_name) = LOWER(p_section_filter))
    )
    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'approved'),
        'pending_requests', COUNT(*) FILTER (WHERE LOWER(status) = 'pending'),
        'rejected_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'rejected'),
        'cancelled_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled'),
        'on_leave_today', COUNT(DISTINCT applicant_id) FILTER (WHERE LOWER(status) = 'approved' AND CURRENT_DATE BETWEEN start_date AND end_date),
        'approved_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'approved')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'pending_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'pending')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'rejected_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'rejected')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'cancelled_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1)
    )
    INTO v_kpi
    FROM scoped_apps;

    WITH class_stats AS (
        SELECT
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COUNT(*)::INT AS total_requests,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::INT AS pending_count,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::INT AS approved_count
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id FROM public.student_class_assignments sca WHERE sca.student_id = p.id AND sca.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
        GROUP BY COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')
        ORDER BY COUNT(*) DESC, class_name ASC LIMIT 8
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(cs)), '[]'::jsonb) INTO v_class_breakdown FROM class_stats cs;

    WITH filtered_apps AS (
        SELECT
            la.id,
            COALESCE(NULLIF(la.request_code, ''), 'LV-' || UPPER(SUBSTRING(la.id::TEXT FROM 1 FOR 6))) AS request_code,
            la.applicant_id, p.full_name AS student_name, p.full_name AS applicant_name, p.avatar_url,
            COALESCE(NULLIF(TRIM(sca.roll_number), ''), p.roll_number::TEXT, '') AS roll_number,
            COALESCE(p.admission_number, '') AS admission_number,
            COALESCE(ac.id::TEXT, '') AS class_id, COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.id::TEXT, '') AS section_id, COALESCE(asec.name, '—') AS section_name,
            COALESCE(NULLIF(TRIM(la.contact_number), ''), NULLIF(TRIM(p.guardian_phone), ''), NULLIF(TRIM(p.father_phone), ''), NULLIF(TRIM(p.mother_phone), ''), p.phone, '') AS guardian_phone,
            p.email AS student_email, 'student'::TEXT AS applicant_role, la.leave_type_id,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex, COALESCE(lt.color_hex, '#4F46E5') AS leave_type_color,
            la.start_date, la.end_date,
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5, 1), CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1) END) AS billable_days,
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5, 1), CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1) END) AS days_count,
            GREATEST(1, (la.end_date - la.start_date + 1))::INT AS total_calendar_days,
            COALESCE(la.holidays_count, 0) AS holidays_count, COALESCE(la.overlap_days_count, 0) AS overlap_days_count,
            COALESCE(la.half_day_type, 'FULL_DAY') AS half_day_type, la.reason,
            LOWER(COALESCE(la.status, 'pending')) AS status, la.attachment_url, la.contact_number, la.remarks, la.rejection_reason,
            COALESCE(ap.full_name, rev.full_name) AS approved_by_name, COALESCE(la.applied_at, la.created_at) AS applied_at,
            la.created_at, la.approved_at
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        LEFT JOIN public.profiles rev ON rev.id = la.reviewed_by
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
          AND (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL' OR COALESCE(ac.id::TEXT, '') = p_class_filter OR LOWER(COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL' OR COALESCE(asec.id::TEXT, '') = p_section_filter OR LOWER(COALESCE(asec.name, '—')) = LOWER(p_section_filter))
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (UPPER(COALESCE(p_leave_type, 'ALL')) = 'ALL' OR UPPER(COALESCE(lt.name, la.leave_type)) = UPPER(p_leave_type) OR UPPER(la.leave_type) = UPPER(p_leave_type) OR (la.leave_type_id IS NOT NULL AND la.leave_type_id::TEXT = p_leave_type))
          AND (p_from_date IS NULL OR la.end_date >= p_from_date)
          AND (p_to_date IS NULL OR la.start_date <= p_to_date)
          AND (p_search IS NULL OR TRIM(p_search) = '' OR LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.admission_number, '')) LIKE v_search_pattern OR LOWER(COALESCE(sca.roll_number, p.roll_number::TEXT, '')) LIKE v_search_pattern OR LOWER(COALESCE(ac.name, p.class, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern)
    ),
    paged_apps AS (
        SELECT * FROM filtered_apps
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('student_name', 'applicant_name') THEN LOWER(COALESCE(student_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('student_name', 'applicant_name') THEN LOWER(COALESCE(student_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'reason' THEN LOWER(COALESCE(reason, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'reason' THEN LOWER(COALESCE(reason, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            CASE WHEN LOWER(status) = 'pending' THEN 0 ELSE 1 END ASC, created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered_apps),
        COALESCE((SELECT jsonb_agg(to_jsonb(pa)) FROM paged_apps pa), '[]'::jsonb)
    INTO v_total_requests, v_requests;

    SELECT COALESCE(jsonb_agg(u), '[]'::jsonb)
    INTO v_upcoming
    FROM (
        SELECT la.id, la.applicant_id, p.full_name AS student_name, p.full_name AS applicant_name, p.avatar_url,
               COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(asec.name, '—') AS section_name,
               COALESCE(lt.name, la.leave_type) AS leave_type, COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
               la.start_date, la.end_date, (CURRENT_DATE BETWEEN la.start_date AND la.end_date) AS is_on_leave_today,
               CASE WHEN la.start_date = la.end_date THEN TO_CHAR(la.start_date, 'DD Mon') WHEN TO_CHAR(la.start_date, 'Mon') = TO_CHAR(la.end_date, 'Mon') THEN TO_CHAR(la.start_date, 'DD') || ' - ' || TO_CHAR(la.end_date, 'DD Mon') ELSE TO_CHAR(la.start_date, 'DD Mon') || ' - ' || TO_CHAR(la.end_date, 'DD Mon') END AS date_range_formatted,
               COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0) AS billable_days, la.status
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (SELECT sca2.class_id, sca2.section_id FROM public.student_class_assignments sca2 WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST LIMIT 1) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        LEFT JOIN LATERAL (SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2 WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL) ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1) lt ON TRUE
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student' AND LOWER(la.status) = 'approved'
          AND la.end_date >= CURRENT_DATE AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
        ORDER BY (CURRENT_DATE BETWEEN la.start_date AND la.end_date) DESC, la.start_date ASC LIMIT 10
    ) u;

    SELECT COALESCE(jsonb_agg(to_jsonb(c) ORDER BY c.display_order ASC, c.name ASC), '[]'::jsonb) INTO v_available_classes
    FROM (SELECT ac.id::TEXT AS id, ac.name, COALESCE(ac.display_order, 999) AS display_order FROM public.academic_classes ac WHERE ac.school_id = p_school_id AND ac.deleted_at IS NULL AND UPPER(COALESCE(ac.status, 'ACTIVE')) = 'ACTIVE') c;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.display_order ASC, s.name ASC), '[]'::jsonb) INTO v_available_sections
    FROM (SELECT asec.id::TEXT AS id, asec.name, asec.class_id::TEXT AS class_id, COALESCE(asec.display_order, 999) AS display_order FROM public.academic_sections asec WHERE asec.school_id = p_school_id AND asec.deleted_at IS NULL AND UPPER(COALESCE(asec.status, 'ACTIVE')) = 'ACTIVE') s;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', COALESCE(v_acad_year, public.fn_resolve_academic_year(CURRENT_DATE, p_school_id)),
            'kpi', COALESCE(v_kpi, '{}'::jsonb), 'requests', COALESCE(v_requests, '[]'::jsonb),
            'class_breakdown', COALESCE(v_class_breakdown, '[]'::jsonb), 'upcoming_leaves', COALESCE(v_upcoming, '[]'::jsonb),
            'available_classes', COALESCE(v_available_classes, '[]'::jsonb), 'available_sections', COALESCE(v_available_sections, '[]'::jsonb),
            'page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', v_total_requests,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC))
        )
    );
END;
$function$;

-- ============================================================================
-- 10. Permission Requests: add start_time / time_range sorting
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_permission_requests(
    p_school_id uuid,
    p_status text DEFAULT 'ALL'::text,
    p_date date DEFAULT NULL::date,
    p_search text DEFAULT ''::text,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_rows JSONB := '[]'::jsonb;
    v_pat TEXT := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(q)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT pr.id, pr.request_code, pr.applicant_id, p.full_name AS applicant_name, p.avatar_url,
               COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::TEXT FROM 1 FOR 4)) AS employee_code,
               COALESCE(p.department, 'General') AS department, pr.applicant_role,
               pr.permission_type, pr.permission_date, pr.start_time, pr.end_time, pr.duration_hours,
               pr.reason, pr.status, pr.rejection_reason, pr.remarks, pr.created_at,
               ap.full_name AS approved_by_name
        FROM public.permission_requests pr
        JOIN public.profiles p ON p.id = pr.applicant_id AND p.school_id = p_school_id
        LEFT JOIN public.profiles ap ON ap.id = pr.approved_by
        WHERE pr.school_id = p_school_id
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR UPPER(pr.status) = UPPER(p_status))
          AND (p_date IS NULL OR pr.permission_date = p_date)
          AND (COALESCE(TRIM(p_search), '') = '' OR LOWER(COALESCE(p.full_name, '')) LIKE v_pat OR LOWER(COALESCE(pr.request_code, '')) LIKE v_pat OR LOWER(COALESCE(pr.reason, '')) LIKE v_pat)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(pr.request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(pr.request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'permission_type' THEN LOWER(COALESCE(pr.permission_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'permission_type' THEN LOWER(COALESCE(pr.permission_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(pr.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(pr.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'duration_hours' THEN COALESCE(pr.duration_hours, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'duration_hours' THEN COALESCE(pr.duration_hours, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'permission_date' THEN pr.permission_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'permission_date' THEN pr.permission_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('time_range', 'start_time') THEN pr.start_time END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('time_range', 'start_time') THEN pr.start_time END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN pr.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN pr.created_at END DESC NULLS LAST,
            pr.created_at DESC
    ) q;
    RETURN v_rows;
END;
$function$;

-- ============================================================================
-- 11. Staff Salary SPs: add remaining column sort branches (department, allowances, bank, period, mode, status, purpose, repaid, outstanding, progress, monthly_emi)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_staff_salary_roster(
    p_school_id uuid,
    p_month_str text DEFAULT '2026-10'::text,
    p_department text DEFAULT NULL::text,
    p_role text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'name'::text,
    p_sort_order text DEFAULT 'ASC'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_offset INT := 0;
    v_staff JSONB := '[]'::jsonb;
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
BEGIN
    v_offset := (v_clean_page - 1) * v_clean_size;

    WITH staff_raw AS (
        SELECT
            p.id AS staff_id,
            p.full_name AS staff_name,
            COALESCE(p.email, '') AS staff_email,
            COALESCE(p.phone, '') AS staff_phone,
            COALESCE(NULLIF(p.department, ''), 'Academic & Teaching') AS department,
            COALESCE(NULLIF(p.role, ''), 'Teacher') AS role_title,
            COALESCE(p.designation, 'Faculty Member') AS designation,
            COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::text, 1, 6)) AS employee_id,
            p.avatar_url,
            COALESCE(payout.basic_pay, struct.basic_pay, 35000.0) AS basic_pay,
            COALESCE(payout.hra, struct.hra, 14000.0) AS hra,
            COALESCE(payout.da, struct.da, 4500.0) AS da,
            COALESCE(payout.ta, struct.ta, 2500.0) AS ta,
            COALESCE(payout.special_allowance, struct.special_allowance, 2000.0) AS special_allowance,
            COALESCE(payout.medical_allowance, struct.medical_allowance, 0.0) AS medical_allowance,
            COALESCE(payout.bonus, 0.0) AS bonus,
            (COALESCE(payout.basic_pay, struct.basic_pay, 35000.0) +
             COALESCE(payout.hra, struct.hra, 14000.0) +
             COALESCE(payout.da, struct.da, 4500.0) +
             COALESCE(payout.ta, struct.ta, 2500.0) +
             COALESCE(payout.special_allowance, struct.special_allowance, 2000.0) +
             COALESCE(payout.medical_allowance, struct.medical_allowance, 0.0) +
             COALESCE(payout.bonus, 0.0)) AS gross_salary,
            COALESCE(payout.pf_deduction, struct.pf_deduction, 1800.0) AS pf_deduction,
            COALESCE(payout.tds, struct.tds, 2500.0) AS tds,
            COALESCE(payout.professional_tax, struct.professional_tax, 200.0) AS professional_tax,
            COALESCE(payout.insurance_deduction, struct.insurance_deduction, 0.0) AS insurance_deduction,
            COALESCE(payout.advance_deduction, 0.0) AS advance_deduction,
            COALESCE(payout.other_deductions, 0.0) AS other_deductions,
            (COALESCE(payout.pf_deduction, struct.pf_deduction, 1800.0) +
             COALESCE(payout.tds, struct.tds, 2500.0) +
             COALESCE(payout.professional_tax, struct.professional_tax, 200.0) +
             COALESCE(payout.insurance_deduction, struct.insurance_deduction, 0.0) +
             COALESCE(payout.advance_deduction, 0.0) +
             COALESCE(payout.other_deductions, 0.0)) AS total_deductions,
            ((COALESCE(payout.basic_pay, struct.basic_pay, 35000.0) +
              COALESCE(payout.hra, struct.hra, 14000.0) +
              COALESCE(payout.da, struct.da, 4500.0) +
              COALESCE(payout.ta, struct.ta, 2500.0) +
              COALESCE(payout.special_allowance, struct.special_allowance, 2000.0) +
              COALESCE(payout.medical_allowance, struct.medical_allowance, 0.0) +
              COALESCE(payout.bonus, 0.0)) -
             (COALESCE(payout.pf_deduction, struct.pf_deduction, 1800.0) +
              COALESCE(payout.tds, struct.tds, 2500.0) +
              COALESCE(payout.professional_tax, struct.professional_tax, 200.0) +
              COALESCE(payout.insurance_deduction, struct.insurance_deduction, 0.0) +
              COALESCE(payout.advance_deduction, 0.0) +
              COALESCE(payout.other_deductions, 0.0))) AS net_salary,
            COALESCE(payout.bank_name, struct.bank_name, p.bank_name, 'HDFC Bank') AS bank_name,
            COALESCE(payout.account_number, struct.account_number, p.account_number, '') AS account_number,
            COALESCE(payout.ifsc_code, struct.ifsc_code, p.ifsc_code, '') AS ifsc_code,
            COALESCE(payout.pan_number, struct.pan_number, p.pan_number, '') AS pan_number,
            COALESCE(payout.payment_mode, struct.payment_mode, 'Direct Bank Transfer (NEFT/RTGS)') AS payment_mode,
            COALESCE(payout.payment_status, 'Pending') AS payout_status,
            payout.id AS payout_id,
            payout.payslip_number,
            payout.payment_date,
            payout.transaction_reference,
            COALESCE((
                SELECT SUM(adv.monthly_deduction)
                FROM public.staff_salary_advances adv
                WHERE adv.staff_id = p.id AND adv.school_id = p.school_id
                  AND adv.status = 'Approved' AND adv.amount_repaid < adv.amount
            ), 0.0) AS active_advance_deduction
        FROM public.profiles p
        LEFT JOIN public.staff_salary_structures struct
            ON p.id = struct.staff_id AND p.school_id = struct.school_id
        LEFT JOIN public.staff_salary_payouts payout
            ON p.id = payout.staff_id AND p.school_id = payout.school_id AND payout.month_str = p_month_str
        WHERE p.school_id = p_school_id
          AND p.role NOT IN ('student', 'parent', 'view_only')
          AND (p_search IS NULL OR p_search = '' OR (
              p.full_name ILIKE '%' || p_search || '%' OR
              p.email ILIKE '%' || p_search || '%' OR
              COALESCE(p.employee_id, '') ILIKE '%' || p_search || '%' OR
              COALESCE(p.designation, '') ILIKE '%' || p_search || '%' OR
              COALESCE(p.department, '') ILIKE '%' || p_search || '%'
          ))
          AND (p_department IS NULL OR p_department IN ('All Departments', 'All', '') OR p.department = p_department)
          AND (p_role IS NULL OR p_role IN ('All Roles', 'All', '') OR p.role = p_role)
    ),
    filtered AS (
        SELECT * FROM staff_raw
        WHERE (
            p_status IS NULL OR p_status IN ('All Status', 'All', 'All Staff', '')
            OR (LOWER(p_status) = 'paid' AND payout_status = 'Paid')
            OR (LOWER(p_status) = 'pending' AND payout_status IN ('Pending', 'Approved'))
            OR (LOWER(p_status) IN ('on-hold', 'on hold', 'review', 'on-hold / review') AND payout_status IN ('On-Hold', 'On Hold', 'Review', 'Rejected'))
            OR (payout_status ILIKE p_status)
        )
    ),
    counted AS (
        SELECT COUNT(*) AS total_items FROM filtered
    ),
    sorted_page AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'gross' THEN gross_salary END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'gross' THEN gross_salary END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'deductions' THEN total_deductions END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'deductions' THEN total_deductions END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('net', 'net_salary') THEN net_salary END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('net', 'net_salary') THEN net_salary END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'status' THEN LOWER(COALESCE(payout_status, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'status' THEN LOWER(COALESCE(payout_status, '')) END DESC NULLS LAST,
            staff_name ASC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        (SELECT total_items FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'staff_id', sp.staff_id,
                    'staff_name', sp.staff_name,
                    'staff_email', sp.staff_email,
                    'staff_phone', sp.staff_phone,
                    'department', sp.department,
                    'role', sp.role_title,
                    'role_title', sp.role_title,
                    'designation', sp.designation,
                    'employee_id', sp.employee_id,
                    'avatar_url', sp.avatar_url,
                    'basic_pay', sp.basic_pay,
                    'hra', sp.hra,
                    'da', sp.da,
                    'ta', sp.ta,
                    'special_allowance', sp.special_allowance,
                    'medical_allowance', sp.medical_allowance,
                    'bonus', sp.bonus,
                    'gross_salary', sp.gross_salary,
                    'pf_deduction', sp.pf_deduction,
                    'tds', sp.tds,
                    'professional_tax', sp.professional_tax,
                    'insurance_deduction', sp.insurance_deduction,
                    'advance_deduction', sp.advance_deduction,
                    'other_deductions', sp.other_deductions,
                    'total_deductions', sp.total_deductions,
                    'net_salary', sp.net_salary,
                    'actual_net_pay', sp.net_salary,
                    'gross_salary_formatted', '₹ ' || TO_CHAR(sp.gross_salary, 'FM99,99,990.00'),
                    'total_deductions_formatted', '₹ ' || TO_CHAR(sp.total_deductions, 'FM99,99,990.00'),
                    'net_salary_formatted', '₹ ' || TO_CHAR(sp.net_salary, 'FM99,99,990.00'),
                    'bank_name', sp.bank_name,
                    'account_number', sp.account_number,
                    'ifsc_code', sp.ifsc_code,
                    'pan_number', sp.pan_number,
                    'payment_mode', sp.payment_mode,
                    'status', sp.payout_status,
                    'payout_id', sp.payout_id,
                    'payslip_number', sp.payslip_number,
                    'payment_date', sp.payment_date,
                    'transaction_reference', sp.transaction_reference,
                    'active_advance_deduction', sp.active_advance_deduction
                )
            ),
            '[]'::jsonb
        )
    INTO v_total_items, v_staff
    FROM sorted_page sp;

    v_total_pages := GREATEST(1, CEIL(v_total_items::NUMERIC / v_clean_size)::INT);

    RETURN jsonb_build_object(
        'success', true,
        'page', v_clean_page,
        'page_size', v_clean_size,
        'total_items', v_total_items,
        'total_pages', v_total_pages,
        'staff', v_staff
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_staff_salary_structures_catalog(
    p_school_id uuid,
    p_department text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'name'::text,
    p_sort_order text DEFAULT 'ASC'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_offset INT := 0;
    v_structures JSONB := '[]'::jsonb;
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
BEGIN
    v_offset := (v_clean_page - 1) * v_clean_size;

    WITH struct_raw AS (
        SELECT
            p.id AS staff_id,
            p.full_name AS staff_name,
            COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::text, 1, 6)) AS employee_id,
            COALESCE(p.department, 'Academic & Teaching') AS department,
            COALESCE(p.role, 'Teacher') AS role_title,
            COALESCE(p.designation, p.role, 'Faculty Member') AS designation,
            struct.id AS structure_id,
            COALESCE(struct.basic_pay, 35000.0) AS basic_pay,
            COALESCE(struct.hra, 14000.0) AS hra,
            COALESCE(struct.da, 5000.0) AS da,
            COALESCE(struct.ta, 3000.0) AS ta,
            COALESCE(struct.special_allowance, 4000.0) AS special_allowance,
            COALESCE(struct.medical_allowance, 2000.0) AS medical_allowance,
            (COALESCE(struct.hra, 14000.0) + COALESCE(struct.da, 5000.0) + COALESCE(struct.ta, 3000.0) +
             COALESCE(struct.special_allowance, 4000.0) + COALESCE(struct.medical_allowance, 2000.0)) AS total_allowances,
            COALESCE(struct.gross_salary, 63000.0) AS gross_salary,
            COALESCE(struct.pf_deduction, 4200.0) AS pf_deduction,
            COALESCE(struct.tds, 2500.0) AS tds,
            COALESCE(struct.professional_tax, 200.0) AS professional_tax,
            COALESCE(struct.insurance_deduction, 1000.0) AS insurance_deduction,
            COALESCE(struct.total_deductions, 7900.0) AS total_deductions,
            COALESCE(struct.net_salary, 55100.0) AS net_salary,
            COALESCE(struct.bank_name, p.bank_name, 'HDFC Bank') AS bank_name,
            COALESCE(struct.account_number, p.account_number, '') AS account_number,
            COALESCE(struct.ifsc_code, p.ifsc_code, '') AS ifsc_code,
            COALESCE(struct.pan_number, p.pan_number, '') AS pan_number,
            COALESCE(struct.payment_mode, 'Direct Bank Transfer (NEFT/RTGS)') AS payment_mode,
            COALESCE(struct.status, 'ACTIVE') AS status,
            struct.updated_at
        FROM public.staff_salary_structures struct
        INNER JOIN public.profiles p
            ON struct.staff_id = p.id AND struct.school_id = p.school_id
        WHERE struct.school_id = p_school_id
          AND p.role != 'student'
          AND (p_department IS NULL OR p_department IN ('All Departments', 'All', '') OR p.department = p_department)
          AND (p_search IS NULL OR p_search = '' OR (
              p.full_name ILIKE '%' || p_search || '%' OR
              p.employee_id ILIKE '%' || p_search || '%' OR
              p.department ILIKE '%' || p_search || '%' OR
              p.designation ILIKE '%' || p_search || '%' OR
              p.role ILIKE '%' || p_search || '%'
          ))
    ),
    counted AS (
        SELECT COUNT(*) AS total_items FROM struct_raw
    ),
    sorted_page AS (
        SELECT * FROM struct_raw
        ORDER BY
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'basic' THEN basic_pay END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'basic' THEN basic_pay END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('allowances', 'total_allowances') THEN total_allowances END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('allowances', 'total_allowances') THEN total_allowances END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'gross' THEN gross_salary END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'gross' THEN gross_salary END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'deductions' THEN total_deductions END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'deductions' THEN total_deductions END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'net' THEN net_salary END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'net' THEN net_salary END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('bank', 'bank_name') THEN LOWER(COALESCE(bank_name, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('bank', 'bank_name') THEN LOWER(COALESCE(bank_name, '')) END DESC NULLS LAST,
            staff_name ASC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        (SELECT total_items FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'staff_id', sp.staff_id,
                    'staff_name', sp.staff_name,
                    'employee_id', sp.employee_id,
                    'department', sp.department,
                    'role', sp.role_title,
                    'designation', sp.designation,
                    'structure_id', sp.structure_id,
                    'basic_pay', sp.basic_pay,
                    'hra', sp.hra,
                    'da', sp.da,
                    'ta', sp.ta,
                    'special_allowance', sp.special_allowance,
                    'medical_allowance', sp.medical_allowance,
                    'total_allowances', sp.total_allowances,
                    'gross_salary', sp.gross_salary,
                    'pf_deduction', sp.pf_deduction,
                    'tds', sp.tds,
                    'professional_tax', sp.professional_tax,
                    'insurance_deduction', sp.insurance_deduction,
                    'total_deductions', sp.total_deductions,
                    'net_salary', sp.net_salary,
                    'bank_name', sp.bank_name,
                    'account_number', sp.account_number,
                    'ifsc_code', sp.ifsc_code,
                    'pan_number', sp.pan_number,
                    'payment_mode', sp.payment_mode,
                    'status', sp.status,
                    'updated_at', sp.updated_at
                )
            ),
            '[]'::jsonb
        )
    INTO v_total_items, v_structures
    FROM sorted_page sp;

    v_total_items := COALESCE(v_total_items, 0);
    v_total_pages := GREATEST(1, CEIL(v_total_items::NUMERIC / v_clean_size));

    RETURN jsonb_build_object(
        'success', true,
        'page', v_clean_page,
        'page_size', v_clean_size,
        'total_items', v_total_items,
        'total_pages', v_total_pages,
        'structures', v_structures
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_staff_payslips_master(
    p_school_id uuid,
    p_month_str text DEFAULT '2026-10'::text,
    p_department text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'payslip_number'::text,
    p_sort_order text DEFAULT 'DESC'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_offset INT := 0;
    v_payslips JSONB := '[]'::jsonb;
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
BEGIN
    v_offset := (v_clean_page - 1) * v_clean_size;

    WITH ps_raw AS (
        SELECT
            payout.id,
            payout.payslip_number,
            payout.staff_id,
            p.full_name AS staff_name,
            COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::text, 1, 6)) AS employee_id,
            COALESCE(p.department, 'Academic & Teaching') AS department,
            COALESCE(p.role, 'Teacher') AS role_title,
            COALESCE(p.designation, 'Faculty Member') AS designation,
            COALESCE(p.email, '') AS email,
            COALESCE(p.phone, '') AS phone,
            payout.month,
            payout.year,
            payout.month_str,
            payout.basic_pay,
            payout.hra,
            payout.da,
            payout.ta,
            payout.special_allowance,
            COALESCE(payout.medical_allowance, 0.0) AS medical_allowance,
            payout.bonus,
            (COALESCE(payout.basic_pay,0) + COALESCE(payout.hra,0) + COALESCE(payout.da,0) +
             COALESCE(payout.ta,0) + COALESCE(payout.special_allowance,0) +
             COALESCE(payout.medical_allowance,0) + COALESCE(payout.bonus,0)) AS gross_earnings,
            payout.pf_deduction,
            payout.tds,
            payout.professional_tax,
            COALESCE(payout.insurance_deduction, 0.0) AS insurance_deduction,
            COALESCE(payout.advance_deduction, 0.0) AS advance_deduction,
            COALESCE(payout.other_deductions, 0.0) AS other_deductions,
            (COALESCE(payout.pf_deduction,0) + COALESCE(payout.tds,0) + COALESCE(payout.professional_tax,0) +
             COALESCE(payout.insurance_deduction,0) + COALESCE(payout.advance_deduction,0) +
             COALESCE(payout.other_deductions,0)) AS total_deductions,
            ((COALESCE(payout.basic_pay,0) + COALESCE(payout.hra,0) + COALESCE(payout.da,0) +
              COALESCE(payout.ta,0) + COALESCE(payout.special_allowance,0) +
              COALESCE(payout.medical_allowance,0) + COALESCE(payout.bonus,0)) -
             (COALESCE(payout.pf_deduction,0) + COALESCE(payout.tds,0) + COALESCE(payout.professional_tax,0) +
              COALESCE(payout.insurance_deduction,0) + COALESCE(payout.advance_deduction,0) +
              COALESCE(payout.other_deductions,0))) AS net_pay,
            payout.payment_status,
            payout.payment_date,
            payout.payment_mode,
            payout.transaction_reference,
            COALESCE(struct.bank_name, p.bank_name, 'HDFC Bank') AS bank_name,
            COALESCE(struct.account_number, p.account_number, '') AS account_number,
            COALESCE(struct.ifsc_code, p.ifsc_code, '') AS ifsc_code,
            COALESCE(struct.pan_number, p.pan_number, '') AS pan_number
        FROM public.staff_salary_payouts payout
        INNER JOIN public.profiles p ON payout.staff_id = p.id AND payout.school_id = p.school_id
        LEFT JOIN public.staff_salary_structures struct ON payout.staff_id = struct.staff_id AND payout.school_id = struct.school_id
        WHERE payout.school_id = p_school_id
          AND payout.month_str = p_month_str
          AND p.role NOT IN ('student', 'parent', 'view_only')
          AND (p_department IS NULL OR p_department IN ('All Departments', 'All', '') OR p.department = p_department)
          AND (p_search IS NULL OR p_search = '' OR (
              p.full_name ILIKE '%' || p_search || '%' OR
              COALESCE(p.employee_id, '') ILIKE '%' || p_search || '%' OR
              payout.payslip_number ILIKE '%' || p_search || '%'
          ))
    ),
    counted AS (
        SELECT COUNT(*) AS total_items FROM ps_raw
    ),
    sorted_page AS (
        SELECT * FROM ps_raw
        ORDER BY
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'payslip_number' THEN payslip_number END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'payslip_number' THEN payslip_number END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('period', 'month_str') THEN month_str END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('period', 'month_str') THEN month_str END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'gross' THEN gross_earnings END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'gross' THEN gross_earnings END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'deductions' THEN total_deductions END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'deductions' THEN total_deductions END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'net' THEN net_pay END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'net' THEN net_pay END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('mode', 'payment_mode') THEN LOWER(COALESCE(payment_mode, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('mode', 'payment_mode') THEN LOWER(COALESCE(payment_mode, '')) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('status', 'payment_status') THEN LOWER(COALESCE(payment_status, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('status', 'payment_status') THEN LOWER(COALESCE(payment_status, '')) END DESC NULLS LAST,
            payslip_number DESC, id ASC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        (SELECT total_items FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', sp.id,
                    'payslip_number', sp.payslip_number,
                    'staff_id', sp.staff_id,
                    'staff_name', sp.staff_name,
                    'employee_id', sp.employee_id,
                    'department', sp.department,
                    'role', sp.role_title,
                    'designation', sp.designation,
                    'email', sp.email,
                    'phone', sp.phone,
                    'month', sp.month,
                    'year', sp.year,
                    'month_str', sp.month_str,
                    'basic_pay', sp.basic_pay,
                    'hra', sp.hra,
                    'da', sp.da,
                    'ta', sp.ta,
                    'special_allowance', sp.special_allowance,
                    'medical_allowance', sp.medical_allowance,
                    'bonus', sp.bonus,
                    'gross_earnings', sp.gross_earnings,
                    'pf_deduction', sp.pf_deduction,
                    'tds', sp.tds,
                    'professional_tax', sp.professional_tax,
                    'insurance_deduction', sp.insurance_deduction,
                    'advance_deduction', sp.advance_deduction,
                    'other_deductions', sp.other_deductions,
                    'total_deductions', sp.total_deductions,
                    'net_pay', sp.net_pay,
                    'gross_formatted', '₹ ' || TO_CHAR(sp.gross_earnings, 'FM99,99,990.00'),
                    'total_deductions_formatted', '₹ ' || TO_CHAR(sp.total_deductions, 'FM99,99,990.00'),
                    'net_formatted', '₹ ' || TO_CHAR(sp.net_pay, 'FM99,99,990.00'),
                    'payment_status', sp.payment_status,
                    'payment_date', sp.payment_date,
                    'payment_mode', sp.payment_mode,
                    'transaction_reference', sp.transaction_reference,
                    'bank_name', sp.bank_name,
                    'account_number', sp.account_number,
                    'ifsc_code', sp.ifsc_code,
                    'pan_number', sp.pan_number
                )
            ),
            '[]'::jsonb
        )
    INTO v_total_items, v_payslips
    FROM sorted_page sp;

    v_total_pages := GREATEST(1, CEIL(v_total_items::NUMERIC / v_clean_size)::INT);

    RETURN jsonb_build_object(
        'success', true,
        'page', v_clean_page,
        'page_size', v_clean_size,
        'total_items', v_total_items,
        'total_pages', v_total_pages,
        'payslips', v_payslips
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_staff_advances_master(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_order text DEFAULT 'DESC'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_offset INT := 0;
    v_advances JSONB := '[]'::jsonb;
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
BEGIN
    v_offset := (v_clean_page - 1) * v_clean_size;

    WITH adv_raw AS (
        SELECT
            adv.id,
            adv.staff_id,
            p.full_name AS staff_name,
            COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::text, 1, 6)) AS employee_id,
            COALESCE(p.department, 'Academic & Teaching') AS department,
            adv.amount,
            adv.purpose_type,
            adv.reason,
            adv.repayment_months,
            adv.monthly_deduction,
            COALESCE(adv.amount_repaid, 0.0) AS amount_repaid,
            GREATEST(0.0, adv.amount - COALESCE(adv.amount_repaid, 0.0)) AS outstanding_balance,
            LEAST(100.0, ROUND((COALESCE(adv.amount_repaid, 0.0) / adv.amount * 100.0)::numeric, 1)) AS progress_pct,
            adv.status,
            adv.disbursed_at,
            adv.created_at,
            adv.remarks
        FROM public.staff_salary_advances adv
        JOIN public.profiles p ON adv.staff_id = p.id AND adv.school_id = p.school_id
        WHERE adv.school_id = p_school_id
          AND (p_status IS NULL OR p_status IN ('All Status', 'All', '') OR adv.status ILIKE p_status)
          AND (p_search IS NULL OR p_search = '' OR (
              p.full_name ILIKE '%' || p_search || '%' OR
              p.employee_id ILIKE '%' || p_search || '%' OR
              adv.purpose_type ILIKE '%' || p_search || '%'
          ))
    ),
    counted AS (
        SELECT COUNT(*) AS total_items FROM adv_raw
    ),
    sorted_page AS (
        SELECT * FROM adv_raw
        ORDER BY
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'name' THEN LOWER(staff_name) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'department' THEN LOWER(COALESCE(department, '')) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('purpose', 'purpose_type') THEN LOWER(COALESCE(purpose_type, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('purpose', 'purpose_type') THEN LOWER(COALESCE(purpose_type, '')) END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'amount' THEN amount END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'amount' THEN amount END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('repaid', 'amount_repaid') THEN amount_repaid END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('repaid', 'amount_repaid') THEN amount_repaid END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('outstanding', 'outstanding_balance') THEN outstanding_balance END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('outstanding', 'outstanding_balance') THEN outstanding_balance END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('progress', 'progress_pct') THEN progress_pct END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('progress', 'progress_pct') THEN progress_pct END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) IN ('monthly_emi', 'monthly_deduction') THEN monthly_deduction END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) IN ('monthly_emi', 'monthly_deduction') THEN monthly_deduction END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            created_at DESC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        (SELECT total_items FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', sp.id,
                    'staff_id', sp.staff_id,
                    'staff_name', sp.staff_name,
                    'employee_id', sp.employee_id,
                    'department', sp.department,
                    'amount', sp.amount,
                    'amount_formatted', '₹ ' || TO_CHAR(sp.amount, 'FM99,99,990.00'),
                    'purpose_type', sp.purpose_type,
                    'reason', sp.reason,
                    'repayment_months', sp.repayment_months,
                    'monthly_deduction', sp.monthly_deduction,
                    'monthly_deduction_formatted', '₹ ' || TO_CHAR(sp.monthly_deduction, 'FM99,99,990.00'),
                    'amount_repaid', sp.amount_repaid,
                    'amount_repaid_formatted', '₹ ' || TO_CHAR(sp.amount_repaid, 'FM99,99,990.00'),
                    'outstanding_balance', sp.outstanding_balance,
                    'outstanding_balance_formatted', '₹ ' || TO_CHAR(sp.outstanding_balance, 'FM99,99,990.00'),
                    'progress_pct', sp.progress_pct,
                    'status', sp.status,
                    'disbursed_at', sp.disbursed_at,
                    'created_at', sp.created_at,
                    'remarks', sp.remarks
                )
            ),
            '[]'::jsonb
        )
    INTO v_total_items, v_advances
    FROM sorted_page sp;

    v_total_pages := GREATEST(1, CEIL(v_total_items::NUMERIC / v_clean_size)::INT);

    RETURN jsonb_build_object(
        'success', true,
        'page', v_clean_page,
        'page_size', v_clean_size,
        'total_items', v_total_items,
        'total_pages', v_total_pages,
        'advances', v_advances
    );
END;
$function$;
