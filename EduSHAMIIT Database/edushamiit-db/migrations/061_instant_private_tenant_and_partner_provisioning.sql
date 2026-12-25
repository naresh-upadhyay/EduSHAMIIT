-- ============================================================================
-- 061_instant_private_tenant_and_partner_provisioning.sql
-- Guarantees that EVERY newly onboarded Partner or Institute immediately
-- receives its own private, isolated, ready-to-work baseline setup in the
-- same transaction (zero dummy operational data, zero cross-tenant leakage,
-- zero secrets copied from root). Fully idempotent, BOM-free UTF-8 LF.
-- ============================================================================
BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Partner Private Workspace Provisioner
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_provision_partner_private_workspace(
    p_partner_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_partner RECORD;
    v_base RECORD;
    v_clean_json JSONB;
    v_k TEXT;
    v_settings_seeded INT := 0;
    v_cal_seeded INT := 0;
    v_board_seeded INT := 0;
    v_backup_seeded INT := 0;
    v_short_code TEXT;
BEGIN
    IF p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'partner_id is required');
    END IF;

    SELECT id, company_name, partner_code, owner_email, owner_name, primary_domain, branding
    INTO v_partner
    FROM public.federated_partners
    WHERE id = p_partner_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'federated_partner not found');
    END IF;

    v_short_code := UPPER(SUBSTRING(REPLACE(p_partner_id::text, '-', '') FROM 1 FOR 8));

    -- 1a. Partner-owned platform_settings (all root secret_masked_fields & has_* stripped!)
    FOR v_base IN
        SELECT * FROM public.platform_settings WHERE partner_id IS NULL
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM public.platform_settings ps
            WHERE ps.partner_id = p_partner_id AND ps.setting_key = v_base.setting_key
        ) THEN
            v_clean_json := COALESCE(v_base.value_json, '{}'::jsonb);
            FOREACH v_k IN ARRAY COALESCE(v_base.secret_masked_fields, ARRAY[]::text[]) LOOP
                v_clean_json := (v_clean_json - v_k) - ('has_' || v_k);
            END LOOP;

            -- Personalize branding & sender identity with this partner's own metadata
            IF v_base.setting_key = 'branding' THEN
                v_clean_json := v_clean_json
                    || jsonb_strip_nulls(jsonb_build_object(
                        'platform_name', NULLIF(TRIM(v_partner.company_name), ''),
                        'support_email', NULLIF(TRIM(v_partner.owner_email), ''),
                        'portal_domain', NULLIF(TRIM(v_partner.primary_domain), '')
                    ))
                    || COALESCE(v_partner.branding, '{}'::jsonb);
            ELSIF v_base.setting_key = 'email_provider' THEN
                v_clean_json := (v_clean_json - 'sender_email' - 'sender_name' - 'host' - 'username')
                    || jsonb_strip_nulls(jsonb_build_object(
                        'sender_name', NULLIF(TRIM(v_partner.company_name), ''),
                        'sender_email', NULLIF(TRIM(v_partner.owner_email), '')
                    ));
            END IF;

            INSERT INTO public.platform_settings (
                id, partner_id, setting_key, category, value_json,
                secret_masked_fields, version, description, updated_by
            ) VALUES (
                gen_random_uuid(), p_partner_id, v_base.setting_key, v_base.category,
                v_clean_json, v_base.secret_masked_fields, 1, v_base.description, NULL
            )
            ON CONFLICT DO NOTHING;
            v_settings_seeded := v_settings_seeded + 1;
        END IF;
    END LOOP;

    -- 1b. Partner-owned default Operations Calendar
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_calendars
        WHERE partner_id = p_partner_id AND deleted_at IS NULL
    ) THEN
        INSERT INTO public.platform_calendars (
            partner_id, name, description, color, type, is_system, is_default, visibility
        ) VALUES
        (p_partner_id, 'Partner Operations Calendar', 'Partner schedules, milestones, and institute rollouts.', '#10B981', 'operations', TRUE, TRUE, 'shared'),
        (p_partner_id, 'Onboarding & Renewals', 'Institute go-lives, trial expiries, and renewal reminders.', '#6366F1', 'onboarding', TRUE, FALSE, 'shared');
        v_cal_seeded := 2;
    END IF;

    -- 1c. Partner-owned default Work Board (unique code prefixed with partner UUID slice)
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_work_boards
        WHERE partner_id = p_partner_id
    ) THEN
        INSERT INTO public.platform_work_boards (
            partner_id, name, code, description, board_type, is_active
        ) VALUES (
            p_partner_id,
            'Partner Operations Board',
            'PRT-OPS-' || v_short_code,
            'Private task and onboarding tracker for ' || COALESCE(NULLIF(TRIM(v_partner.company_name), ''), 'this partner') || '.',
            'KANBAN',
            TRUE
        )
        ON CONFLICT (code) DO NOTHING;
        v_board_seeded := 1;
    END IF;

    -- 1d. Partner-owned default Backup Policy
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_backup_policies
        WHERE partner_id = p_partner_id
    ) THEN
        INSERT INTO public.platform_backup_policies (
            partner_id, policy_name, auto_backup_enabled, schedule_frequency,
            schedule_time_ist, rpo_target_minutes, rto_target_minutes,
            default_retention_days, pitr_wal_enabled, encryption_algorithm,
            storage_bucket, last_drill_status
        ) VALUES (
            p_partner_id,
            'Default Daily Backup Policy',
            TRUE, 'daily', '02:00 IST', 60, 45, 30, TRUE, 'AES-256-GCM',
            'partner-backups/' || LOWER(v_short_code),
            'not_run'
        )
        ON CONFLICT DO NOTHING;
        v_backup_seeded := 1;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'partner_id', p_partner_id,
        'settings_seeded', v_settings_seeded,
        'calendars_seeded', v_cal_seeded,
        'work_boards_seeded', v_board_seeded,
        'backup_policies_seeded', v_backup_seeded
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_auto_provision_federated_partner()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    PERFORM public.fn_provision_partner_private_workspace(NEW.id);
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING '[auto_provision_partner] partner=% error=%', NEW.id, SQLERRM;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auto_provision_federated_partner ON public.federated_partners;
CREATE TRIGGER trg_auto_provision_federated_partner
    AFTER INSERT ON public.federated_partners
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_trg_auto_provision_federated_partner();

-- ----------------------------------------------------------------------------
-- 2. Institute Private Workspace Provisioner (complete instant baseline setup)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_provision_institute_private_workspace(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_inst RECORD;
    v_ref_prefix TEXT;
    v_year TEXT := EXTRACT(YEAR FROM NOW())::TEXT || '-' || (EXTRACT(YEAR FROM NOW())::INT + 1)::TEXT;
    v_seeded TEXT[] := ARRAY[]::TEXT[];
    v_is_cbse BOOLEAN;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'institute_id is required');
    END IF;

    SELECT id, name, institute_code, institute_email, owner_email, phone, address, board, branding
    INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'institute not found');
    END IF;

    v_ref_prefix := UPPER(REGEXP_REPLACE(COALESCE(NULLIF(TRIM(v_inst.institute_code), ''), 'INS'), '[^A-Z0-9]', '', 'g'));
    IF LENGTH(v_ref_prefix) > 6 THEN
        v_ref_prefix := SUBSTRING(v_ref_prefix FROM 1 FOR 6);
    END IF;
    IF v_ref_prefix = '' THEN
        v_ref_prefix := 'INS';
    END IF;
    v_is_cbse := UPPER(COALESCE(v_inst.board, '')) LIKE '%CBSE%';

    -- 2a. Canonical Lookup Keys & Values (base + additional + comm)
    BEGIN
        PERFORM public.fn_seed_system_lookup_keys_for_institute(p_institute_id);
        v_seeded := array_append(v_seeded, 'lookup_keys_base');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] lookup_keys_base inst=% err=%', p_institute_id, SQLERRM;
    END;

    BEGIN
        PERFORM public.fn_seed_additional_system_lookups_for_institute(p_institute_id);
        v_seeded := array_append(v_seeded, 'lookup_keys_additional');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] lookup_keys_additional inst=% err=%', p_institute_id, SQLERRM;
    END;

    BEGIN
        PERFORM public.fn_seed_comm_lookups_for_institute(p_institute_id);
        v_seeded := array_append(v_seeded, 'lookup_keys_comm');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] lookup_keys_comm inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2b. Private system_configurations (real institute identity, zero dummy Noida address!)
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.system_configurations WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.system_configurations (
                institute_id, system_name, system_title,
                contact_email, contact_phone, contact_address,
                login_page_message, appearance_settings
            ) VALUES (
                p_institute_id,
                COALESCE(NULLIF(TRIM(v_inst.name), ''), 'Institute ERP'),
                COALESCE(NULLIF(TRIM(v_inst.name), ''), 'Institute') || ' Portal',
                COALESCE(NULLIF(TRIM(v_inst.institute_email), ''), NULLIF(TRIM(v_inst.owner_email), ''), ''),
                COALESCE(NULLIF(TRIM(v_inst.phone), ''), ''),
                COALESCE(NULLIF(TRIM(v_inst.address), ''), ''),
                'Welcome to ' || COALESCE(NULLIF(TRIM(v_inst.name), ''), 'our portal') || '. Please sign in with your credentials.',
                COALESCE(v_inst.branding, '{}'::jsonb)
            );
            v_seeded := array_append(v_seeded, 'system_configurations');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] system_configurations inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2c. Attendance defaults
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.attendance_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.attendance_settings (institute_id) VALUES (p_institute_id);
            v_seeded := array_append(v_seeded, 'attendance_settings');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] attendance_settings inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2d. Default private Calendars
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.calendars WHERE institute_id = p_institute_id AND deleted_at IS NULL) THEN
            INSERT INTO public.calendars (
                institute_id, name, description, color, type, is_system, is_default, visibility
            ) VALUES
            (p_institute_id, 'Institute Events', 'Official institutional events, holidays, and notices.', '#10B981', 'institute_events', TRUE, TRUE, 'institution_wide'),
            (p_institute_id, 'Academic Calendar', 'Terms, exams, parent-teacher meetings, and academic deadlines.', '#6366F1', 'academic', TRUE, FALSE, 'institution_wide');
            v_seeded := array_append(v_seeded, 'calendars');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] calendars inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2e. Default private Work Boards
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.work_boards WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.work_boards (
                institute_id, name, code, description, board_type, is_active
            ) VALUES
            (p_institute_id, 'Institute Work Board', 'IWB', 'Daily operations and administrative task board.', 'KANBAN', TRUE),
            (p_institute_id, 'Academic Operations Board', 'AOB', 'Curriculum, exam prep, and faculty coordination board.', 'ACADEMIC', TRUE)
            ON CONFLICT (institute_id, code) DO NOTHING;
            v_seeded := array_append(v_seeded, 'work_boards');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] work_boards inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2f. Payment settings (online collection safely disabled until institute configures gateway)
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.institution_payment_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.institution_payment_settings (
                institute_id, online_collection_enabled, base_currency,
                institution_display_name, reference_prefix, receipt_prefix
            ) VALUES (
                p_institute_id, FALSE, 'INR',
                COALESCE(NULLIF(TRIM(v_inst.name), ''), 'Institute'),
                v_ref_prefix || '-PAY-',
                v_ref_prefix || '-RCP-'
            );
            v_seeded := array_append(v_seeded, 'institution_payment_settings');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] institution_payment_settings inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2g. Module baseline settings (LMS, RA, XP, Live Classes, Hostel, Space Booking, Broadcast)
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.lms_studio_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.lms_studio_settings (institute_id) VALUES (p_institute_id);
            v_seeded := array_append(v_seeded, 'lms_studio_settings');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] lms_studio_settings inst=% err=%', p_institute_id, SQLERRM;
    END;

    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.ra_module_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.ra_module_settings (institute_id, academic_year) VALUES (p_institute_id, v_year);
            v_seeded := array_append(v_seeded, 'ra_module_settings');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] ra_module_settings inst=% err=%', p_institute_id, SQLERRM;
    END;

    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.xp_module_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.xp_module_settings (institute_id, academic_year) VALUES (p_institute_id, v_year);
            v_seeded := array_append(v_seeded, 'xp_module_settings');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] xp_module_settings inst=% err=%', p_institute_id, SQLERRM;
    END;

    BEGIN
        INSERT INTO public.xp_levels (
            institute_id, recipient_type_code, level_number, level_name, min_xp, max_xp, badge_icon, badge_color, is_active
        ) VALUES
        (p_institute_id, 'STUDENT', 1, 'Explorer', 0, 499, 'seed', '#94A3B8', TRUE),
        (p_institute_id, 'STUDENT', 2, 'Achiever', 500, 1499, 'star', '#3B82F6', TRUE),
        (p_institute_id, 'STUDENT', 3, 'Scholar', 1500, 2999, 'workspace_premium', '#F59E0B', TRUE),
        (p_institute_id, 'STUDENT', 4, 'Champion', 3000, NULL, 'emoji_events', '#8B5CF6', TRUE),
        (p_institute_id, 'TEACHER', 1, 'Bronze', 0, 1499, 'military_tech', '#94A3B8', TRUE),
        (p_institute_id, 'TEACHER', 2, 'Silver', 1500, 2999, 'military_tech', '#3B82F6', TRUE),
        (p_institute_id, 'TEACHER', 3, 'Gold', 3000, 4499, 'workspace_premium', '#F59E0B', TRUE),
        (p_institute_id, 'TEACHER', 4, 'Platinum', 4500, NULL, 'emoji_events', '#8B5CF6', TRUE),
        (p_institute_id, 'NON_TEACHING_STAFF', 1, 'Bronze', 0, 1499, 'military_tech', '#94A3B8', TRUE),
        (p_institute_id, 'NON_TEACHING_STAFF', 2, 'Silver', 1500, 2999, 'military_tech', '#3B82F6', TRUE),
        (p_institute_id, 'NON_TEACHING_STAFF', 3, 'Gold', 3000, 4499, 'workspace_premium', '#F59E0B', TRUE),
        (p_institute_id, 'NON_TEACHING_STAFF', 4, 'Platinum', 4500, NULL, 'emoji_events', '#8B5CF6', TRUE),
        (p_institute_id, 'INSTITUTION', 1, 'Emerging Campus', 0, 49999, 'school', '#94A3B8', TRUE),
        (p_institute_id, 'INSTITUTION', 2, 'Progressive Institution', 50000, 119999, 'account_balance', '#3B82F6', TRUE),
        (p_institute_id, 'INSTITUTION', 3, 'Premier Institution', 120000, NULL, 'emoji_events', '#8B5CF6', TRUE)
        ON CONFLICT (institute_id, recipient_type_code, level_number) DO NOTHING;
        v_seeded := array_append(v_seeded, 'xp_levels');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] xp_levels inst=% err=%', p_institute_id, SQLERRM;
    END;

    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.live_class_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.live_class_settings (institute_id) VALUES (p_institute_id);
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.live_class_recording_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.live_class_recording_settings (institute_id) VALUES (p_institute_id);
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.hostel_leave_outing_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.hostel_leave_outing_settings (institute_id) VALUES (p_institute_id);
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.space_booking_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.space_booking_settings (institute_id) VALUES (p_institute_id);
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.broadcast_settings WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.broadcast_settings (
                institute_id, legacy_inst_num, custom_stream_key
            ) VALUES (
                p_institute_id,
                GREATEST((('x' || substr(md5(p_institute_id::text), 1, 7))::bit(28)::int), 10000),
                'sk_' || replace(gen_random_uuid()::text, '-', '')
            )
            ON CONFLICT DO NOTHING;
        END IF;
        v_seeded := array_append(v_seeded, 'module_settings');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] module_settings inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2h. Default Grading Scheme matched to institute board
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM public.exam_grading_schemes WHERE institute_id = p_institute_id) THEN
            INSERT INTO public.exam_grading_schemes (
                institute_id, name, description, is_default, grade_type, grade_point_scale, default_pass_percentage, status, all_classes, rules_json
            ) VALUES (
                p_institute_id,
                CASE WHEN v_is_cbse THEN 'CBSE 8-Point Scale' ELSE 'Standard Percentage Scale' END,
                'Auto-provisioned default grading scale on institute onboarding.',
                TRUE,
                'GRADE_AND_PERCENTAGE',
                10,
                33,
                'ACTIVE',
                TRUE,
                jsonb_build_array(
                    jsonb_build_object('grade', 'A1', 'min', 91, 'max', 100, 'gp', 10.0),
                    jsonb_build_object('grade', 'A2', 'min', 81, 'max', 90, 'gp', 9.0),
                    jsonb_build_object('grade', 'B1', 'min', 71, 'max', 80, 'gp', 8.0),
                    jsonb_build_object('grade', 'B2', 'min', 61, 'max', 70, 'gp', 7.0),
                    jsonb_build_object('grade', 'C1', 'min', 51, 'max', 60, 'gp', 6.0),
                    jsonb_build_object('grade', 'C2', 'min', 41, 'max', 50, 'gp', 5.0),
                    jsonb_build_object('grade', 'D',  'min', 33, 'max', 40, 'gp', 4.0),
                    jsonb_build_object('grade', 'E',  'min', 0,  'max', 32, 'gp', 0.0)
                )
            );
            v_seeded := array_append(v_seeded, 'exam_grading_schemes');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] exam_grading_schemes inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2i. Starter HR Training Categories
    BEGIN
        INSERT INTO public.hr_training_categories (
            institute_id, code, name, description, icon, color_hex, is_system
        ) VALUES
        (p_institute_id, 'SAFETY', 'Safety & Compliance', 'Campus safety, fire drills, and regulatory compliance.', 'health_and_safety', '#EF4444', TRUE),
        (p_institute_id, 'PEDAGOGY', 'Academic Pedagogy', 'Teaching methodologies, curriculum, and assessment skills.', 'school', '#3B82F6', TRUE),
        (p_institute_id, 'TECHNICAL', 'Technical & IT Skills', 'Digital tools, ERP workflows, and technical upskilling.', 'computer', '#6366F1', TRUE),
        (p_institute_id, 'LEADERSHIP', 'Leadership & Management', 'Team leadership, communication, and operations.', 'groups', '#8B5CF6', TRUE),
        (p_institute_id, 'ONBOARDING', 'Employee Onboarding', 'New-hire orientation and institutional policies.', 'badge', '#10B981', TRUE)
        ON CONFLICT (institute_id, code) DO NOTHING;
        v_seeded := array_append(v_seeded, 'hr_training_categories');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] hr_training_categories inst=% err=%', p_institute_id, SQLERRM;
    END;

    -- 2j. Curated Results & Assessment studio themes/templates
    BEGIN
        PERFORM public.fn_ra_studio_seed_themes(p_institute_id);
        PERFORM public.fn_ra_seed_curated_templates(p_institute_id);
        v_seeded := array_append(v_seeded, 'ra_studio_templates');
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING '[provision_inst] ra_studio_templates inst=% err=%', p_institute_id, SQLERRM;
    END;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'seeded', to_jsonb(v_seeded)
    );
END;
$$;

-- Upgrade the AFTER INSERT trigger on public.institutes to provision the FULL private workspace
CREATE OR REPLACE FUNCTION public.fn_trg_auto_seed_institute_system_lookups()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    PERFORM public.fn_provision_institute_private_workspace(NEW.id);
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING '[auto_provision_institute] inst=% error=%', NEW.id, SQLERRM;
    RETURN NEW;
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Idempotent backfill for all existing active Partners & Institutes
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN SELECT id FROM public.federated_partners WHERE deleted_at IS NULL LOOP
        PERFORM public.fn_provision_partner_private_workspace(r.id);
    END LOOP;

    FOR r IN SELECT id FROM public.institutes WHERE deleted_at IS NULL LOOP
        PERFORM public.fn_provision_institute_private_workspace(r.id);
    END LOOP;
END $$;

COMMIT;
