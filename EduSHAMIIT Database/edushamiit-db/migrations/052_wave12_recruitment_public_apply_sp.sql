-- Migration 052: Wave 12 Stored Procedures & N+1 Elimination (EduSHAMIIT Backend)
-- Converts recruitment.py::submit_public_application (13 sequential queries + code loop)
-- into 1 atomic transaction.

CREATE SEQUENCE IF NOT EXISTS public.recruitment_app_ref_seq START 1001;

CREATE OR REPLACE FUNCTION public.fn_recruitment_submit_public_application(
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_job_id UUID := NULLIF(p_payload->>'job_id', '')::uuid;
    v_email TEXT := LOWER(BTRIM(COALESCE(p_payload->>'email', '')));
    v_full_name TEXT := BTRIM(COALESCE(p_payload->>'full_name', ''));
    v_phone TEXT := p_payload->>'phone';
    v_job RECORD;
    v_inst_id UUID;
    v_dup_ref TEXT;
    v_gender TEXT := NULL;
    v_g_raw TEXT;
    v_dob DATE := NULL;
    v_skills TEXT[] := ARRAY[]::TEXT[];
    v_exp NUMERIC := COALESCE(NULLIF(p_payload->>'total_experience', '')::numeric, 0);
    v_notice INT := COALESCE(NULLIF(p_payload->>'notice_period_days', '')::int, 0);
    v_exp_sal NUMERIC := NULLIF(p_payload->>'expected_salary', '')::numeric;
    v_cur_sal NUMERIC := NULLIF(p_payload->>'current_salary', '')::numeric;
    v_cand_id UUID;
    v_max_num INT;
    v_cand_code TEXT;
    v_app_ref TEXT;
    v_app_id UUID;
    v_applied_date TIMESTAMPTZ;
    v_resume_doc_id UUID;
    v_resume_url TEXT := p_payload->>'resume_url';
    v_custom_answers JSONB := CASE
        WHEN p_payload->'custom_answers' IS NULL OR jsonb_typeof(p_payload->'custom_answers') = 'null'
        THEN NULL ELSE p_payload->'custom_answers' END;
BEGIN
    SELECT j.id, j.institute_id, j.job_title, j.job_code, j.department, j.location, j.employment_type,
           j.is_public, j.publishing_status, j.application_deadline, s.name AS institute_name
    INTO v_job
    FROM public.recruitment_jobs j
    LEFT JOIN public.institutes s ON j.institute_id = s.id
    WHERE j.id = v_job_id AND j.is_deleted = FALSE
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 404, 'detail', 'Job opening does not exist or has been removed.');
    END IF;

    v_inst_id := v_job.institute_id;

    IF NOT COALESCE(v_job.is_public, FALSE) OR v_job.publishing_status <> 'Active' THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 400, 'detail', 'Applications for this position are currently closed.');
    END IF;

    IF v_job.application_deadline IS NOT NULL AND v_job.application_deadline < CURRENT_DATE THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 400, 'detail', 'Application deadline for this position has passed.');
    END IF;

    SELECT a.application_reference INTO v_dup_ref
    FROM public.recruitment_applications a
    JOIN public.recruitment_candidates c ON a.candidate_id = c.id
    WHERE a.job_id = v_job_id AND LOWER(c.email) = v_email AND a.is_deleted = FALSE
    LIMIT 1;

    IF FOUND THEN
        RETURN jsonb_build_object(
            'error', TRUE, 'status_code', 409,
            'detail', 'You have already applied for this position. Reference: ' || COALESCE(NULLIF(v_dup_ref, ''), 'already recorded')
        );
    END IF;

    v_g_raw := INITCAP(BTRIM(COALESCE(p_payload->>'gender', '')));
    IF v_g_raw IN ('Male', 'Female', 'Other') THEN
        v_gender := v_g_raw;
    END IF;

    IF NULLIF(BTRIM(COALESCE(p_payload->>'date_of_birth', '')), '') IS NOT NULL THEN
        BEGIN
            v_dob := (p_payload->>'date_of_birth')::date;
        EXCEPTION WHEN OTHERS THEN
            v_dob := NULL;
        END;
    END IF;

    IF p_payload->'skills' IS NOT NULL AND jsonb_typeof(p_payload->'skills') = 'array' THEN
        SELECT COALESCE(array_agg(x), ARRAY[]::TEXT[])
        INTO v_skills
        FROM jsonb_array_elements_text(p_payload->'skills') AS x;
    END IF;

    SELECT id INTO v_cand_id
    FROM public.recruitment_candidates
    WHERE institute_id = v_inst_id AND LOWER(email) = v_email AND is_deleted = FALSE
    LIMIT 1;

    IF v_cand_id IS NOT NULL THEN
        UPDATE public.recruitment_candidates
        SET full_name = v_full_name,
            phone = v_phone,
            current_organization = COALESCE(NULLIF(p_payload->>'current_organization', ''), current_organization),
            current_designation = COALESCE(NULLIF(p_payload->>'current_job_title', ''), current_designation),
            experience_years = GREATEST(COALESCE(experience_years, 0), v_exp),
            qualification = COALESCE(NULLIF(p_payload->>'highest_qualification', ''), qualification),
            specialization = COALESCE(NULLIF(p_payload->>'specialization', ''), specialization),
            expected_salary = COALESCE(v_exp_sal, expected_salary),
            notice_period_days = CASE WHEN v_notice > 0 THEN v_notice ELSE notice_period_days END,
            resume_url = COALESCE(v_resume_url, resume_url),
            city = COALESCE(NULLIF(p_payload->>'city', ''), city),
            state = COALESCE(NULLIF(p_payload->>'state', ''), state),
            gender = COALESCE(v_gender, gender),
            date_of_birth = COALESCE(v_dob, date_of_birth),
            skills = CASE WHEN array_length(skills, 1) IS NULL OR array_length(skills, 1) = 0 THEN v_skills ELSE skills END,
            updated_at = NOW()
        WHERE id = v_cand_id;
    ELSE
        SELECT COALESCE(MAX(SUBSTRING(candidate_code FROM 'CAN-[0-9]{4}-([0-9]+)')::INT), 0)
        INTO v_max_num
        FROM public.recruitment_candidates
        WHERE institute_id = v_inst_id;

        LOOP
            v_max_num := v_max_num + 1;
            v_cand_code := 'CAN-' || EXTRACT(YEAR FROM CURRENT_DATE)::int::text || '-' || LPAD(v_max_num::text, 4, '0');
            EXIT WHEN NOT EXISTS (
                SELECT 1 FROM public.recruitment_candidates
                WHERE institute_id = v_inst_id AND candidate_code = v_cand_code
            );
        END LOOP;

        INSERT INTO public.recruitment_candidates (
            institute_id, candidate_code, full_name, email, phone,
            gender, date_of_birth,
            qualification, specialization, experience_years, current_organization, current_designation,
            expected_salary, notice_period_days,
            skills, resume_url, source, city, state, notes
        ) VALUES (
            v_inst_id, v_cand_code, v_full_name, v_email, v_phone,
            v_gender, v_dob,
            NULLIF(p_payload->>'highest_qualification', ''),
            NULLIF(p_payload->>'specialization', ''),
            v_exp,
            NULLIF(p_payload->>'current_organization', ''),
            NULLIF(p_payload->>'current_job_title', ''),
            v_exp_sal, v_notice,
            v_skills, v_resume_url, 'Public Careers',
            NULLIF(p_payload->>'city', ''),
            NULLIF(p_payload->>'state', ''),
            'Applied via Public Careers portal'
        )
        RETURNING id INTO v_cand_id;
    END IF;

    v_app_ref := 'APP-' || EXTRACT(YEAR FROM CURRENT_DATE)::int::text || '-' ||
                 LPAD(nextval('public.recruitment_app_ref_seq')::text, 6, '0');

    INSERT INTO public.recruitment_applications (
        institute_id, candidate_id, job_id, current_stage, stage_status,
        application_reference, custom_answers, cover_letter, why_join_us,
        linkedin_url, portfolio_url, work_mode_preference, notice_period_days,
        current_salary, expected_salary
    ) VALUES (
        v_inst_id, v_cand_id, v_job_id, 'Applied', 'New',
        v_app_ref, v_custom_answers,
        NULLIF(p_payload->>'cover_letter', ''),
        NULLIF(p_payload->>'why_join_us', ''),
        NULLIF(p_payload->>'linkedin_url', ''),
        NULLIF(p_payload->>'portfolio_url', ''),
        NULLIF(p_payload->>'work_mode_preference', ''),
        v_notice, v_cur_sal, v_exp_sal
    )
    RETURNING id, applied_date INTO v_app_id, v_applied_date;

    INSERT INTO public.recruitment_stage_history (
        institute_id, application_id, candidate_id, from_stage, to_stage, notes
    ) VALUES (
        v_inst_id, v_app_id, v_cand_id, NULL, 'Applied', 'Applied via Public Careers portal'
    );

    SELECT id INTO v_resume_doc_id
    FROM public.recruitment_candidate_documents
    WHERE candidate_id = v_cand_id AND institute_id = v_inst_id
      AND (document_type = 'Resume' OR file_url = v_resume_url)
    LIMIT 1;

    IF v_resume_doc_id IS NOT NULL THEN
        UPDATE public.recruitment_candidate_documents
        SET file_url = v_resume_url, title = 'Resume - ' || v_full_name, uploaded_at = NOW()
        WHERE id = v_resume_doc_id;
    ELSE
        INSERT INTO public.recruitment_candidate_documents (
            institute_id, candidate_id, document_type, title, file_url
        ) VALUES (
            v_inst_id, v_cand_id, 'Resume', 'Resume - ' || v_full_name, v_resume_url
        );
    END IF;

    RETURN jsonb_build_object(
        'ok', TRUE,
        'institute_id', v_inst_id::text,
        'candidate_id', v_cand_id::text,
        'application_id', v_app_id::text,
        'application_reference', v_app_ref,
        'applied_date', v_applied_date,
        'job', to_jsonb(v_job)
    );
END;
$$;
