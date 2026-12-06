-- ============================================================================
-- Migration 672: Preserve Pre-Change Setting Version Snapshots for Rollback
-- Description:
--   Backfills initial version snapshots into platform_setting_versions and ensures
--   fn_platform_save_setting always preserves v_row.version before bumping.
-- ============================================================================

BEGIN;

INSERT INTO public.platform_setting_versions (setting_id, setting_key, version, value_json, change_note, changed_by)
SELECT ps.id, ps.setting_key, ps.version, ps.value_json, 'Initial baseline v' || ps.version, ps.updated_by
FROM public.platform_settings ps
WHERE NOT EXISTS (
    SELECT 1 FROM public.platform_setting_versions psv
    WHERE psv.setting_id = ps.id AND psv.version = ps.version
);

CREATE OR REPLACE FUNCTION public.fn_platform_save_setting(
    p_setting_key TEXT,
    p_value_json JSONB,
    p_change_note TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
    v_new_ver INT;
    v_existing_val JSONB;
    v_merged JSONB;
    v_k TEXT;
BEGIN
    SELECT * INTO v_row FROM public.platform_settings WHERE setting_key = p_setting_key;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Setting key not found');
    END IF;

    v_existing_val := COALESCE(v_row.value_json, '{}'::jsonb);

    -- Guarantee baseline version exists in history before mutating
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_setting_versions
        WHERE setting_id = v_row.id AND version = v_row.version
    ) THEN
        INSERT INTO public.platform_setting_versions (setting_id, setting_key, version, value_json, change_note, changed_by)
        VALUES (v_row.id, p_setting_key, v_row.version, v_existing_val, 'Pre-update baseline v' || v_row.version, v_row.updated_by);
    END IF;

    v_merged := v_existing_val || COALESCE(p_value_json, '{}'::jsonb);
    v_new_ver := v_row.version + 1;

    FOREACH v_k IN ARRAY v_row.secret_masked_fields LOOP
        IF v_merged ? v_k AND NULLIF(TRIM(v_merged->>v_k), '') IS NOT NULL AND (v_merged->>v_k) <> '********' THEN
            v_merged := (v_merged - v_k) || jsonb_build_object('has_' || v_k, TRUE);
        ELSIF v_merged ? v_k THEN
            v_merged := v_merged - v_k;
        END IF;
    END LOOP;

    UPDATE public.platform_settings
    SET value_json = v_merged, version = v_new_ver, updated_by = p_actor_id, updated_at = NOW()
    WHERE id = v_row.id;

    INSERT INTO public.platform_setting_versions (setting_id, setting_key, version, value_json, change_note, changed_by)
    VALUES (v_row.id, p_setting_key, v_new_ver, v_merged, p_change_note, p_actor_id);

    RETURN jsonb_build_object('success', TRUE, 'setting_key', p_setting_key, 'version', v_new_ver, 'value_json', v_merged);
END;
$$;

COMMIT;
