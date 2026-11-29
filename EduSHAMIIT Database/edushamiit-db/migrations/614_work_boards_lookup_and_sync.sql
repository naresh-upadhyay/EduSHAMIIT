-- ============================================================================
-- Migration 614: Work Management Boards via Universal Lookup Key-Value Table
-- ============================================================================
-- 1. Seeds 'WORK_BOARD' lookup_key and lookup_values for all schools so Boards
--    information in Work Management is driven by the Lookup Key-Value SSOT API.
-- 2. Syncs existing public.work_boards rows <-> public.lookup_values ('WORK_BOARD').
-- 3. Adds bidirectional trigger so adding/updating/deactivating WORK_BOARD values
--    in Lookup Management keeps public.work_boards synchronized (preserving FK
--    referential integrity on work_items.board_id and work_sprints.board_id).
-- 4. Enhances sp_list_board_kanban to resolve WORK_BOARD lookup codes/IDs/names.
-- ============================================================================

DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
    v_wb RECORD;
    v_sort INT;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- 1. Ensure WORK_BOARD key exists in lookup_keys
        SELECT id INTO v_key_id
        FROM public.lookup_keys
        WHERE school_id = v_school.id
          AND UPPER(key_code) = 'WORK_BOARD'
          AND deleted_at IS NULL
        LIMIT 1;

        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (
                id, school_id, key_code, key_name, description, key_type, icon, status
            ) VALUES (
                gen_random_uuid(),
                v_school.id,
                'WORK_BOARD',
                'Work Board',
                'Agile & Operations Work Management Boards (synced with work_boards)',
                'SYSTEM',
                'dashboard_outlined',
                'ACTIVE'
            )
            RETURNING id INTO v_key_id;
        END IF;

        -- 2. Sync any existing rows from public.work_boards into lookup_values
        v_sort := 1;
        FOR v_wb IN
            SELECT id, name, code, description, is_active, created_at
            FROM public.work_boards
            WHERE school_id = v_school.id
            ORDER BY created_at ASC, name ASC
        LOOP
            INSERT INTO public.lookup_values (
                id, school_id, lookup_key_id, value_code, value_name, description, status, sort_order
            ) VALUES (
                gen_random_uuid(),
                v_school.id,
                v_key_id,
                UPPER(TRIM(v_wb.code)),
                TRIM(v_wb.name),
                COALESCE(NULLIF(TRIM(v_wb.description), ''), TRIM(v_wb.name) || ' work tracking board'),
                CASE WHEN COALESCE(v_wb.is_active, TRUE) THEN 'ACTIVE' ELSE 'INACTIVE' END,
                v_sort
            )
            ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
            DO UPDATE SET
                value_name = EXCLUDED.value_name,
                description = COALESCE(NULLIF(TRIM(lookup_values.description), ''), EXCLUDED.description),
                status = EXCLUDED.status,
                updated_at = NOW();

            v_sort := v_sort + 1;
        END LOOP;

        -- 3. Ensure default canonical boards exist in lookup_values (even for new schools)
        INSERT INTO public.lookup_values (
            id, school_id, lookup_key_id, value_code, value_name, description, status, sort_order
        )
        SELECT
            gen_random_uuid(),
            v_school.id,
            v_key_id,
            seed.code,
            seed.name,
            seed.descr,
            'ACTIVE',
            seed.sort_ord
        FROM (
            VALUES
                ('IWB', 'Institute Work Board', 'Main institute-wide agile work board.', 1),
                ('ACB', 'Academic Board', 'Curriculum, homework, assessments and academic planning board.', 2),
                ('ITB', 'IT & Infra Board', 'Campus networks, smart classrooms, maintenance and IT operations.', 3)
        ) AS seed(code, name, descr, sort_ord)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.lookup_values lv
            WHERE lv.lookup_key_id = v_key_id
              AND lv.deleted_at IS NULL
              AND (UPPER(TRIM(lv.value_code)) = UPPER(seed.code)
                   OR UPPER(TRIM(lv.value_name)) = UPPER(seed.name))
        );

        -- 4. Backfill public.work_boards for any active WORK_BOARD lookup value missing a board row
        INSERT INTO public.work_boards (
            id, school_id, name, code, description, board_type, is_active
        )
        SELECT
            gen_random_uuid(),
            v_school.id,
            lv.value_name,
            UPPER(TRIM(lv.value_code)),
            lv.description,
            'KANBAN',
            (lv.status = 'ACTIVE' AND lv.deleted_at IS NULL)
        FROM public.lookup_values lv
        WHERE lv.lookup_key_id = v_key_id
          AND lv.deleted_at IS NULL
          AND NOT EXISTS (
              SELECT 1 FROM public.work_boards wb
              WHERE wb.school_id = v_school.id
                AND (UPPER(TRIM(wb.code)) = UPPER(TRIM(lv.value_code))
                     OR UPPER(TRIM(wb.name)) = UPPER(TRIM(lv.value_name)))
          );
    END LOOP;
END $$;


-- ============================================================================
-- 5. Bidirectional Sync Trigger: lookup_values ('WORK_BOARD') -> work_boards
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_trg_sync_work_board_lookup()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_key_code VARCHAR(150);
    v_is_active BOOLEAN;
    v_existing_id UUID;
BEGIN
    IF pg_trigger_depth() > 1 THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_OP = 'DELETE' THEN
        SELECT key_code INTO v_key_code
        FROM public.lookup_keys
        WHERE id = OLD.lookup_key_id;

        IF UPPER(COALESCE(v_key_code, '')) = 'WORK_BOARD' THEN
            UPDATE public.work_boards
            SET is_active = FALSE, updated_at = NOW()
            WHERE school_id = OLD.school_id
              AND (UPPER(TRIM(code)) = UPPER(TRIM(OLD.value_code))
                   OR UPPER(TRIM(name)) = UPPER(TRIM(OLD.value_name)));
        END IF;
        RETURN OLD;
    END IF;

    SELECT key_code INTO v_key_code
    FROM public.lookup_keys
    WHERE id = NEW.lookup_key_id;

    IF UPPER(COALESCE(v_key_code, '')) != 'WORK_BOARD' THEN
        RETURN NEW;
    END IF;

    v_is_active := (COALESCE(NEW.status, 'ACTIVE') = 'ACTIVE' AND NEW.deleted_at IS NULL);

    -- Check if matching work_boards row exists by old code/name or new code/name
    SELECT id INTO v_existing_id
    FROM public.work_boards
    WHERE school_id = NEW.school_id
      AND (
          UPPER(TRIM(code)) = UPPER(TRIM(NEW.value_code))
          OR (TG_OP = 'UPDATE' AND UPPER(TRIM(code)) = UPPER(TRIM(OLD.value_code)))
          OR UPPER(TRIM(name)) = UPPER(TRIM(NEW.value_name))
          OR (TG_OP = 'UPDATE' AND UPPER(TRIM(name)) = UPPER(TRIM(OLD.value_name)))
      )
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.work_boards
        SET name = TRIM(NEW.value_name),
            code = UPPER(TRIM(NEW.value_code)),
            description = COALESCE(NEW.description, description),
            is_active = v_is_active,
            updated_at = NOW()
        WHERE id = v_existing_id;
    ELSE
        INSERT INTO public.work_boards (
            id, school_id, name, code, description, board_type, is_active
        ) VALUES (
            gen_random_uuid(),
            NEW.school_id,
            TRIM(NEW.value_name),
            UPPER(TRIM(NEW.value_code)),
            NEW.description,
            'KANBAN',
            v_is_active
        )
        ON CONFLICT (school_id, code) DO UPDATE
        SET name = EXCLUDED.name,
            description = EXCLUDED.description,
            is_active = EXCLUDED.is_active,
            updated_at = NOW();
    END IF;

    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_sync_work_board_lookup ON public.lookup_values;
CREATE TRIGGER trg_sync_work_board_lookup
AFTER INSERT OR UPDATE OR DELETE ON public.lookup_values
FOR EACH ROW
EXECUTE FUNCTION public.fn_trg_sync_work_board_lookup();


-- ============================================================================
-- 6. Helper function to resolve any Board ref (wb.id, lv.id, code, name)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_resolve_work_board_id(
    p_school_id UUID,
    p_board_ref VARCHAR
)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
AS $function$
DECLARE
    v_clean VARCHAR := TRIM(COALESCE(p_board_ref, ''));
    v_uuid UUID;
    v_board_id UUID;
    v_lv_code VARCHAR;
    v_lv_name VARCHAR;
BEGIN
    IF v_clean = '' OR LOWER(v_clean) IN ('all', 'none', 'null', 'undefined', '*', 'all boards') THEN
        RETURN NULL;
    END IF;

    BEGIN
        v_uuid := v_clean::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_uuid := NULL;
    END;

    -- 1. Direct match on work_boards.id
    IF v_uuid IS NOT NULL THEN
        SELECT id INTO v_board_id
        FROM public.work_boards
        WHERE id = v_uuid AND (school_id = p_school_id OR p_school_id IS NULL)
        LIMIT 1;
        IF v_board_id IS NOT NULL THEN
            RETURN v_board_id;
        END IF;

        -- 2. Match via lookup_values.id for key_code = 'WORK_BOARD'
        SELECT lv.value_code, lv.value_name INTO v_lv_code, v_lv_name
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE lv.id = v_uuid
          AND UPPER(lk.key_code) = 'WORK_BOARD'
          AND lv.deleted_at IS NULL
        LIMIT 1;

        IF v_lv_code IS NOT NULL OR v_lv_name IS NOT NULL THEN
            SELECT id INTO v_board_id
            FROM public.work_boards
            WHERE school_id = p_school_id
              AND (UPPER(TRIM(code)) = UPPER(TRIM(COALESCE(v_lv_code, '')))
                   OR UPPER(TRIM(name)) = UPPER(TRIM(COALESCE(v_lv_name, ''))))
            LIMIT 1;
            IF v_board_id IS NOT NULL THEN
                RETURN v_board_id;
            END IF;
        END IF;
    END IF;

    -- 3. Match via lookup_values code or name first, then work_boards
    SELECT lv.value_code, lv.value_name INTO v_lv_code, v_lv_name
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id
      AND UPPER(lk.key_code) = 'WORK_BOARD'
      AND lv.deleted_at IS NULL
      AND (UPPER(TRIM(lv.value_code)) = UPPER(v_clean)
           OR LOWER(TRIM(lv.value_name)) = LOWER(v_clean)
           OR LOWER(lv.value_name) ILIKE '%' || LOWER(v_clean) || '%')
    ORDER BY
      CASE
        WHEN UPPER(TRIM(lv.value_code)) = UPPER(v_clean) THEN 0
        WHEN LOWER(TRIM(lv.value_name)) = LOWER(v_clean) THEN 1
        ELSE 2
      END,
      lv.sort_order ASC
    LIMIT 1;

    IF v_lv_code IS NOT NULL OR v_lv_name IS NOT NULL THEN
        SELECT id INTO v_board_id
        FROM public.work_boards
        WHERE school_id = p_school_id
          AND (UPPER(TRIM(code)) = UPPER(TRIM(COALESCE(v_lv_code, '')))
               OR LOWER(TRIM(name)) = LOWER(TRIM(COALESCE(v_lv_name, ''))))
        LIMIT 1;
        IF v_board_id IS NOT NULL THEN
            RETURN v_board_id;
        END IF;
    END IF;

    -- 4. Fallback direct match on work_boards code/name/aliases
    SELECT id INTO v_board_id
    FROM public.work_boards
    WHERE school_id = p_school_id
      AND (
          UPPER(TRIM(code)) = UPPER(v_clean)
          OR LOWER(TRIM(name)) = LOWER(v_clean)
          OR (LOWER(v_clean) = 'default' AND UPPER(code) = 'IWB')
          OR (LOWER(v_clean) = 'academic' AND UPPER(code) = 'ACB')
          OR (LOWER(v_clean) IN ('it', 'infra', 'it & infra') AND UPPER(code) = 'ITB')
          OR name ILIKE '%' || v_clean || '%'
      )
    LIMIT 1;

    RETURN v_board_id;
END;
$function$;
