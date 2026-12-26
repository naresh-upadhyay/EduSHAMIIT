-- Migration 062: Persistent Docker Container Resource Configurations
-- Stores desired per-container CPU / RAM / swap / PIDs / restart policy overrides
-- applied live via Docker Engine POST /containers/{id}/update so deployments can
-- detect drift and re-apply saved limits with full auditability.

CREATE TABLE IF NOT EXISTS public.docker_container_resource_configs (
    container_name        TEXT PRIMARY KEY,
    project               TEXT,
    memory_mb             INTEGER CHECK (memory_mb IS NULL OR memory_mb >= 0),
    memory_reservation_mb INTEGER CHECK (memory_reservation_mb IS NULL OR memory_reservation_mb >= 0),
    memory_swap_mb        INTEGER CHECK (memory_swap_mb IS NULL OR memory_swap_mb >= -1),
    cpus                  NUMERIC(6,2) CHECK (cpus IS NULL OR cpus >= 0),
    cpu_shares            INTEGER CHECK (cpu_shares IS NULL OR cpu_shares = 0 OR (cpu_shares >= 2 AND cpu_shares <= 262144)),
    pids_limit            INTEGER CHECK (pids_limit IS NULL OR pids_limit >= -1),
    blkio_weight          INTEGER CHECK (blkio_weight IS NULL OR blkio_weight = 0 OR (blkio_weight >= 10 AND blkio_weight <= 1000)),
    restart_policy        TEXT CHECK (restart_policy IS NULL OR restart_policy IN ('no', 'on-failure', 'always', 'unless-stopped')),
    restart_max_retry     INTEGER DEFAULT 0 CHECK (restart_max_retry IS NULL OR restart_max_retry >= 0),
    oom_kill_disable      BOOLEAN,
    notes                 TEXT,
    updated_by_id         UUID,
    updated_by_email      TEXT,
    last_applied_at       TIMESTAMPTZ,
    last_apply_status     TEXT DEFAULT 'applied',
    last_apply_error      TEXT,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_docker_container_configs_project
    ON public.docker_container_resource_configs (project);

REVOKE ALL ON TABLE public.docker_container_resource_configs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.docker_container_resource_configs TO service_role;

CREATE OR REPLACE FUNCTION public.fn_platform_list_container_configs()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'container_name', c.container_name,
                'project', c.project,
                'memory_mb', c.memory_mb,
                'memory_reservation_mb', c.memory_reservation_mb,
                'memory_swap_mb', c.memory_swap_mb,
                'cpus', COALESCE(c.cpus, 0)::double precision,
                'cpu_shares', c.cpu_shares,
                'pids_limit', c.pids_limit,
                'blkio_weight', c.blkio_weight,
                'restart_policy', c.restart_policy,
                'restart_max_retry', COALESCE(c.restart_max_retry, 0),
                'oom_kill_disable', c.oom_kill_disable,
                'notes', c.notes,
                'updated_by_id', c.updated_by_id,
                'updated_by_email', c.updated_by_email,
                'last_applied_at', c.last_applied_at,
                'last_apply_status', c.last_apply_status,
                'last_apply_error', c.last_apply_error,
                'created_at', c.created_at,
                'updated_at', c.updated_at
            )
            ORDER BY c.container_name ASC
        ),
        '[]'::jsonb
    )
    FROM public.docker_container_resource_configs c;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_container_config(
    p_container_name TEXT
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
    SELECT jsonb_build_object(
        'container_name', c.container_name,
        'project', c.project,
        'memory_mb', c.memory_mb,
        'memory_reservation_mb', c.memory_reservation_mb,
        'memory_swap_mb', c.memory_swap_mb,
        'cpus', COALESCE(c.cpus, 0)::double precision,
        'cpu_shares', c.cpu_shares,
        'pids_limit', c.pids_limit,
        'blkio_weight', c.blkio_weight,
        'restart_policy', c.restart_policy,
        'restart_max_retry', COALESCE(c.restart_max_retry, 0),
        'oom_kill_disable', c.oom_kill_disable,
        'notes', c.notes,
        'updated_by_id', c.updated_by_id,
        'updated_by_email', c.updated_by_email,
        'last_applied_at', c.last_applied_at,
        'last_apply_status', c.last_apply_status,
        'last_apply_error', c.last_apply_error,
        'created_at', c.created_at,
        'updated_at', c.updated_at
    )
    FROM public.docker_container_resource_configs c
    WHERE c.container_name = TRIM(p_container_name)
    LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_container_config(
    p_container_name TEXT,
    p_project TEXT DEFAULT NULL,
    p_memory_mb INTEGER DEFAULT NULL,
    p_memory_reservation_mb INTEGER DEFAULT NULL,
    p_memory_swap_mb INTEGER DEFAULT NULL,
    p_cpus NUMERIC DEFAULT NULL,
    p_cpu_shares INTEGER DEFAULT NULL,
    p_pids_limit INTEGER DEFAULT NULL,
    p_blkio_weight INTEGER DEFAULT NULL,
    p_restart_policy TEXT DEFAULT NULL,
    p_restart_max_retry INTEGER DEFAULT 0,
    p_oom_kill_disable BOOLEAN DEFAULT NULL,
    p_notes TEXT DEFAULT NULL,
    p_updated_by_id UUID DEFAULT NULL,
    p_updated_by_email TEXT DEFAULT NULL,
    p_last_apply_status TEXT DEFAULT 'applied',
    p_last_apply_error TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_name TEXT := TRIM(COALESCE(p_container_name, ''));
BEGIN
    IF v_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'container_name is required');
    END IF;

    INSERT INTO public.docker_container_resource_configs (
        container_name, project,
        memory_mb, memory_reservation_mb, memory_swap_mb,
        cpus, cpu_shares, pids_limit, blkio_weight,
        restart_policy, restart_max_retry, oom_kill_disable,
        notes, updated_by_id, updated_by_email,
        last_applied_at, last_apply_status, last_apply_error,
        created_at, updated_at
    ) VALUES (
        v_name, NULLIF(TRIM(COALESCE(p_project, '')), ''),
        p_memory_mb, p_memory_reservation_mb, p_memory_swap_mb,
        p_cpus, p_cpu_shares, p_pids_limit, p_blkio_weight,
        NULLIF(LOWER(TRIM(COALESCE(p_restart_policy, ''))), ''),
        COALESCE(p_restart_max_retry, 0), p_oom_kill_disable,
        NULLIF(TRIM(COALESCE(p_notes, '')), ''),
        p_updated_by_id, NULLIF(TRIM(COALESCE(p_updated_by_email, '')), ''),
        NOW(), COALESCE(NULLIF(TRIM(COALESCE(p_last_apply_status, '')), ''), 'applied'),
        p_last_apply_error,
        NOW(), NOW()
    )
    ON CONFLICT (container_name) DO UPDATE SET
        project               = COALESCE(EXCLUDED.project, docker_container_resource_configs.project),
        memory_mb             = EXCLUDED.memory_mb,
        memory_reservation_mb = EXCLUDED.memory_reservation_mb,
        memory_swap_mb        = EXCLUDED.memory_swap_mb,
        cpus                  = EXCLUDED.cpus,
        cpu_shares            = EXCLUDED.cpu_shares,
        pids_limit            = EXCLUDED.pids_limit,
        blkio_weight          = EXCLUDED.blkio_weight,
        restart_policy        = EXCLUDED.restart_policy,
        restart_max_retry     = EXCLUDED.restart_max_retry,
        oom_kill_disable      = EXCLUDED.oom_kill_disable,
        notes                 = COALESCE(EXCLUDED.notes, docker_container_resource_configs.notes),
        updated_by_id         = COALESCE(EXCLUDED.updated_by_id, docker_container_resource_configs.updated_by_id),
        updated_by_email      = COALESCE(EXCLUDED.updated_by_email, docker_container_resource_configs.updated_by_email),
        last_applied_at       = NOW(),
        last_apply_status     = EXCLUDED.last_apply_status,
        last_apply_error      = EXCLUDED.last_apply_error,
        updated_at            = NOW();

    RETURN jsonb_build_object(
        'success', TRUE,
        'config', public.fn_platform_get_container_config(v_name)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_container_config(
    p_container_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_deleted INT := 0;
BEGIN
    DELETE FROM public.docker_container_resource_configs
    WHERE container_name = TRIM(COALESCE(p_container_name, ''));
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN jsonb_build_object('success', TRUE, 'deleted', v_deleted > 0);
END;
$$;

REVOKE ALL ON FUNCTION public.fn_platform_list_container_configs() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_platform_get_container_config(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_platform_upsert_container_config(TEXT, TEXT, INTEGER, INTEGER, INTEGER, NUMERIC, INTEGER, INTEGER, INTEGER, TEXT, INTEGER, BOOLEAN, TEXT, UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_platform_delete_container_config(TEXT) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.fn_platform_list_container_configs() TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_get_container_config(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_upsert_container_config(TEXT, TEXT, INTEGER, INTEGER, INTEGER, NUMERIC, INTEGER, INTEGER, INTEGER, TEXT, INTEGER, BOOLEAN, TEXT, UUID, TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_delete_container_config(TEXT) TO service_role;
