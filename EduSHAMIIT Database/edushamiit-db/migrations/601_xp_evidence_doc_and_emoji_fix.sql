-- Migration 601: Fix fn_xp_record_evidence_doc schema alignment & repair mojibake emojis in XP tables

CREATE OR REPLACE FUNCTION public.fn_xp_record_evidence_doc(
    p_school_id UUID,
    p_user_id UUID,
    p_file_name TEXT,
    p_file_url TEXT,
    p_mime_type TEXT,
    p_size_bytes BIGINT
) RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
    v_user_id UUID;
BEGIN
    SELECT id INTO v_user_id FROM public.profiles WHERE id = p_user_id LIMIT 1;

    INSERT INTO public.documents (
        school_id,
        user_id,
        document_type,
        file_url,
        file_name,
        verification_status,
        file_size,
        mime_type,
        created_by
    ) VALUES (
        p_school_id,
        v_user_id,
        'xp_evidence',
        p_file_url,
        COALESCE(NULLIF(TRIM(p_file_name), ''), 'xp_evidence'),
        'pending',
        GREATEST(0, COALESCE(p_size_bytes, 0)),
        COALESCE(NULLIF(TRIM(p_mime_type), ''), 'application/octet-stream'),
        v_user_id
    )
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$;

ALTER TABLE public.xp_competitions ALTER COLUMN icon SET DEFAULT '🚀';
ALTER TABLE public.xp_goals ALTER COLUMN icon SET DEFAULT '🎯';
ALTER TABLE public.xp_rewards ALTER COLUMN icon SET DEFAULT '🎁';

CREATE OR REPLACE FUNCTION public._fn_xp_fix_mojibake(p_txt TEXT, p_fallback TEXT)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
    v_res TEXT;
BEGIN
    IF p_txt IS NULL OR TRIM(p_txt) = '' THEN
        RETURN p_fallback;
    END IF;
    -- Only attempt LATIN1 -> UTF8 repair if the string contains C1/Latin1-extended mojibake markers
    IF p_txt ~ '[ðâÃ]' THEN
        BEGIN
            v_res := convert_from(convert_to(p_txt, 'LATIN1'), 'UTF8');
            IF v_res IS NOT NULL AND TRIM(v_res) <> '' THEN
                RETURN v_res;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            RETURN p_fallback;
        END;
    END IF;
    RETURN p_txt;
END;
$$;

UPDATE public.xp_competitions SET icon = public._fn_xp_fix_mojibake(icon, '🏆') WHERE icon ~ '[ðâÃ]';
UPDATE public.xp_goals SET icon = public._fn_xp_fix_mojibake(icon, '🎯') WHERE icon ~ '[ðâÃ]';
UPDATE public.xp_rewards SET icon = public._fn_xp_fix_mojibake(icon, '🎁') WHERE icon ~ '[ðâÃ]';
UPDATE public.achievements SET icon = public._fn_xp_fix_mojibake(icon, '🏅') WHERE icon ~ '[ðâÃ]';

-- Fallback clean mapping for any partial sequences that remained corrupted
UPDATE public.xp_competitions
SET icon = CASE
    WHEN title ILIKE '%Academic%' THEN '🏆'
    WHEN title ILIKE '%Class 10%' THEN '🚀'
    WHEN title ILIKE '%Green%' OR title ILIKE '%Sustainable%' THEN '🌱'
    WHEN title ILIKE '%Reading%' THEN '📚'
    WHEN title ILIKE '%Innovation%' THEN '💡'
    WHEN title ILIKE '%Teaching%' THEN '🎓'
    WHEN title ILIKE '%Digital%' THEN '💻'
    WHEN title ILIKE '%Service%' THEN '🛡️'
    WHEN title ILIKE '%Institution%' THEN '🏛️'
    ELSE '🏆'
END
WHERE icon ~ '[ðâÃ]';

UPDATE public.xp_goals
SET icon = CASE
    WHEN title ILIKE '%Academic%' THEN '🎓'
    WHEN title ILIKE '%Attendance%' THEN '📅'
    WHEN title ILIKE '%Teaching%' THEN '👩‍🏫'
    WHEN title ILIKE '%Operations%' THEN '⚙️'
    WHEN title ILIKE '%Sustainable%' THEN '🌿'
    ELSE '🎯'
END
WHERE icon ~ '[ðâÃ]';

UPDATE public.xp_rewards
SET icon = CASE
    WHEN title ILIKE '%Star Student%' THEN '⭐'
    WHEN title ILIKE '%Certificate%' THEN '📜'
    WHEN title ILIKE '%Medal%' THEN '🏅'
    WHEN title ILIKE '%Book%' THEN '📚'
    WHEN title ILIKE '%Digital%' THEN '🎧'
    WHEN title ILIKE '%Green%' THEN '🌱'
    WHEN title ILIKE '%Sports%' THEN '⚽'
    WHEN title ILIKE '%Merchandise%' THEN '🎒'
    WHEN title ILIKE '%Teaching%' OR title ILIKE '%Trophy%' THEN '🏆'
    WHEN title ILIKE '%Course%' THEN '💻'
    WHEN title ILIKE '%Conference%' OR title ILIKE '%Event%' THEN '🎟️'
    WHEN title ILIKE '%Wellbeing%' OR title ILIKE '%Health%' THEN '❤️'
    WHEN title ILIKE '%Institution%' THEN '🌟'
    ELSE '🎁'
END
WHERE icon ~ '[ðâÃ]';

DROP FUNCTION IF EXISTS public._fn_xp_fix_mojibake(TEXT, TEXT);
