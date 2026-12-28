-- =============================================================================
-- Migration 086: Universal Institute Website Default Seeding & Onboarding Clone
-- -----------------------------------------------------------------------------
-- Fixes newly onboarded / non-default institutes (e.g. academic.shamiit.com)
-- missing full public website pages, sections, navigation, CMS settings,
-- content items, programmes, grades, facilities, campus life, galleries, forms,
-- events, fee schedules, and media folders/assets that template institute
-- 11111111-1111-1111-1111-111111111111 has.
--
-- Guarantees:
--   1. Idempotent template cloning function `fn_website_clone_template_defaults`
--      preserving tenant isolation and localizing text/contact/brand defaults.
--   2. `fn_website_seed_defaults` & `fn_public_ensure_seeded` ensure complete
--      seeding automatically on first access or onboarding.
--   3. Partner onboarding (`fn_platform_register_institute_and_invite`),
--      one-stop onboarding (`fn_onboard_create_institute_record`), and an
--      AFTER INSERT trigger on `public.institutes` seed all defaults automatically.
--   4. Backfills all existing active institutes without overwriting existing
--      customizations.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Universal Idempotent Website Template Cloner
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_website_clone_template_defaults(
    p_institute_id UUID,
    p_template_institute_id UUID DEFAULT '11111111-1111-1111-1111-111111111111'::uuid
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_inst RECORD;
    v_cfg RECORD;
    v_tpl_exists BOOLEAN := FALSE;
    v_tpl_pages INTEGER := 0;
    v_brand TEXT;
    v_email TEXT;
    v_adm_email TEXT;
    v_phone TEXT;
    v_addr TEXT;
    v_primary TEXT;
    v_ctx JSONB;

    v_menu RECORD;
    v_tgt_menu_id UUID;
    v_nav RECORD;
    v_tgt_nav_id UUID;
    v_parent_mapped UUID;

    v_pg RECORD;
    v_tgt_page_id UUID;
    v_sec RECORD;
    v_sec_cnt INTEGER;

    v_ci RECORD;
    v_tgt_ci_id UUID;
    v_alb RECORD;
    v_tgt_alb_id UUID;
    v_frm RECORD;
    v_tgt_frm_id UUID;
    v_fld RECORD;
    v_tgt_fld_id UUID;
    v_fld_parent UUID;

    v_pages_added INTEGER := 0;
    v_items_added INTEGER := 0;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'p_institute_id is required');
    END IF;

    SELECT id, name, address, phone, institute_email, owner_email, custom_domain, branding
    INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Institute not found');
    END IF;

    SELECT contact_email, contact_phone, contact_address
    INTO v_cfg
    FROM public.system_configurations
    WHERE institute_id = p_institute_id
    LIMIT 1;

    v_brand := COALESCE(NULLIF(BTRIM(v_inst.name), ''), 'Institute Portal');
    v_email := COALESCE(
        NULLIF(BTRIM(v_cfg.contact_email), ''),
        NULLIF(BTRIM(v_inst.institute_email), ''),
        NULLIF(BTRIM(v_inst.owner_email), ''),
        'info@institute.edu'
    );
    v_adm_email := v_email;
    v_phone := COALESCE(NULLIF(BTRIM(v_cfg.contact_phone), ''), NULLIF(BTRIM(v_inst.phone), ''), '+91 120 456 7890');
    v_addr := COALESCE(NULLIF(BTRIM(v_cfg.contact_address), ''), NULLIF(BTRIM(v_inst.address), ''), 'Main Campus');
    v_primary := COALESCE(NULLIF(BTRIM(v_inst.branding ->> 'primary_color'), ''), '#1D63DC');

    v_ctx := jsonb_build_object(
        'institute_name', v_brand,
        'email', v_email,
        'admissions_email', v_adm_email,
        'phone', v_phone,
        'admissions_phone', v_phone,
        'address', v_addr,
        'website', COALESCE(NULLIF(BTRIM(v_inst.custom_domain), ''), '')
    );

    -- Check template institute exists & has website pages
    IF p_template_institute_id IS NOT NULL AND p_institute_id <> p_template_institute_id THEN
        SELECT EXISTS(SELECT 1 FROM public.institutes WHERE id = p_template_institute_id AND deleted_at IS NULL)
        INTO v_tpl_exists;
        IF v_tpl_exists THEN
            SELECT COUNT(*) INTO v_tpl_pages
            FROM public.website_pages
            WHERE institute_id = p_template_institute_id AND campus_id IS NULL AND deleted_at IS NULL;
        END IF;
    END IF;

    -- Temp lookup maps for tree/child foreign keys
    CREATE TEMP TABLE IF NOT EXISTS _seed_nav_map (old_id UUID PRIMARY KEY, new_id UUID NOT NULL) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS _seed_folder_map (old_id UUID PRIMARY KEY, new_id UUID NOT NULL) ON COMMIT DROP;
    TRUNCATE _seed_nav_map;
    TRUNCATE _seed_folder_map;

    -- -------------------------------------------------------------------------
    -- A. Theme & Branding (only insert if no institute-level theme exists)
    -- -------------------------------------------------------------------------
    IF v_tpl_pages > 0 THEN
        INSERT INTO public.website_themes (
            institute_id, campus_id, theme_name, primary_color, primary_dark_color,
            secondary_color, accent_color, surface_color, muted_bg_color,
            font_heading, font_body, border_radius_px, utility_bar_enabled,
            utility_bar_links, portal_login_links, header_cta_label, header_cta_route,
            header_style, footer_layout, social_links, seo_defaults, is_published,
            brand_name, tagline, logo_url, favicon_url, subpage_banner_image_url,
            contact_address, contact_phone, contact_email, admissions_phone, admissions_email,
            working_hours, map_config, short_description, alt_logo_dark_url,
            browser_tab_title, typography_config, component_styles, layout_config,
            website_options, custom_presets
        )
        SELECT
            p_institute_id, NULL, t.theme_name, v_primary, t.primary_dark_color,
            t.secondary_color, t.accent_color, t.surface_color, t.muted_bg_color,
            t.font_heading, t.font_body, t.border_radius_px, t.utility_bar_enabled,
            t.utility_bar_links, t.portal_login_links, t.header_cta_label, t.header_cta_route,
            t.header_style,
            public.fn_public_localize_jsonb_ctx(
                COALESCE(t.footer_layout, '{}'::jsonb),
                v_ctx
            ),
            t.social_links,
            public.fn_public_localize_jsonb_ctx(COALESCE(t.seo_defaults, '{}'::jsonb), v_ctx),
            t.is_published,
            NULL,
            COALESCE(NULLIF(public.fn_public_localize_text_ctx(t.tagline, v_ctx), ''), v_brand || ' Portal'),
            t.logo_url,
            t.favicon_url,
            t.subpage_banner_image_url,
            v_addr,
            v_phone,
            v_email,
            v_phone,
            v_adm_email,
            t.working_hours,
            public.fn_public_localize_jsonb_ctx(
                COALESCE(t.map_config, '{}'::jsonb) || jsonb_build_object('title', v_brand, 'subtitle', v_addr, 'full_address', v_brand || ', ' || v_addr),
                v_ctx
            ),
            public.fn_public_localize_text_ctx(t.short_description, v_ctx),
            t.alt_logo_dark_url,
            public.fn_public_localize_text_ctx(t.browser_tab_title, v_ctx),
            t.typography_config,
            t.component_styles,
            t.layout_config,
            t.website_options,
            t.custom_presets
        FROM public.website_themes t
        WHERE t.institute_id = p_template_institute_id AND t.campus_id IS NULL
        ON CONFLICT (institute_id) WHERE campus_id IS NULL DO NOTHING;
    ELSE
        INSERT INTO public.website_themes (
            institute_id, campus_id, primary_color, tagline, logo_url, favicon_url,
            subpage_banner_image_url, contact_address, contact_phone, contact_email
        ) VALUES (
            p_institute_id, NULL, v_primary, v_brand || ' Portal',
            '/api/v1/public/media-asset/brand_crest_logo.png',
            '/api/v1/public/media-asset/brand_crest_logo.png',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            v_addr, v_phone, v_email
        )
        ON CONFLICT (institute_id) WHERE campus_id IS NULL DO NOTHING;
    END IF;

    -- -------------------------------------------------------------------------
    -- B. Website CMS Settings + Default Role Permissions
    -- -------------------------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM public.website_cms_settings WHERE institute_id = p_institute_id AND campus_id IS NULL) THEN
        IF v_tpl_pages > 0 AND EXISTS (SELECT 1 FROM public.website_cms_settings WHERE institute_id = p_template_institute_id AND campus_id IS NULL) THEN
            INSERT INTO public.website_cms_settings (
                institute_id, campus_id, general_settings, contact_social_settings,
                content_display_settings, default_seo_settings, notification_preferences,
                workflow_settings, integrations_config, security_settings,
                webhooks_config, custom_code_sandbox, announcement_settings,
                achievement_settings, birthday_settings
            )
            SELECT
                p_institute_id, NULL,
                s.general_settings,
                COALESCE(s.contact_social_settings, '{}'::jsonb) || jsonb_build_object(
                    'email', v_email,
                    'phone', v_phone,
                    'address', v_addr
                ),
                s.content_display_settings,
                public.fn_public_localize_jsonb_ctx(COALESCE(s.default_seo_settings, '{}'::jsonb), v_ctx),
                s.notification_preferences,
                s.workflow_settings,
                jsonb_set(COALESCE(s.integrations_config, '{}'::jsonb), '{full_website_seeded_v1}', 'true'::jsonb),
                s.security_settings,
                '[]'::jsonb,
                '{}'::jsonb,
                s.announcement_settings,
                s.achievement_settings,
                s.birthday_settings
            FROM public.website_cms_settings s
            WHERE s.institute_id = p_template_institute_id AND s.campus_id IS NULL
            LIMIT 1;
        ELSE
            INSERT INTO public.website_cms_settings (
                institute_id, campus_id, contact_social_settings, integrations_config
            ) VALUES (
                p_institute_id, NULL,
                jsonb_build_object('email', v_email, 'phone', v_phone, 'address', v_addr),
                '{"full_website_seeded_v1": true}'::jsonb
            );
        END IF;
    END IF;

    PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);

    -- Skip full cloning if template institute itself has no pages
    IF v_tpl_pages = 0 THEN
        RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id, 'fallback_only', TRUE);
    END IF;

    -- -------------------------------------------------------------------------
    -- C. Navigation Menus & Hierarchical Navigation Items
    -- -------------------------------------------------------------------------
    FOR v_menu IN
        SELECT * FROM public.website_navigation_menus
        WHERE institute_id = p_template_institute_id AND campus_id IS NULL
        ORDER BY created_at ASC
    LOOP
        SELECT id INTO v_tgt_menu_id
        FROM public.website_navigation_menus
        WHERE institute_id = p_institute_id AND campus_id IS NULL AND menu_key = v_menu.menu_key
        LIMIT 1;

        IF v_tgt_menu_id IS NULL THEN
            INSERT INTO public.website_navigation_menus (institute_id, campus_id, menu_key, title, is_active)
            VALUES (p_institute_id, NULL, v_menu.menu_key, v_menu.title, v_menu.is_active)
            RETURNING id INTO v_tgt_menu_id;
        END IF;

        -- Top-level nav items first
        FOR v_nav IN
            SELECT * FROM public.website_navigation_items
            WHERE menu_id = v_menu.id AND parent_id IS NULL
            ORDER BY sort_order ASC, created_at ASC
        LOOP
            SELECT id INTO v_tgt_nav_id
            FROM public.website_navigation_items
            WHERE menu_id = v_tgt_menu_id
              AND parent_id IS NULL
              AND LOWER(COALESCE(target_url, '')) = LOWER(COALESCE(v_nav.target_url, ''))
            LIMIT 1;

            IF v_tgt_nav_id IS NULL THEN
                INSERT INTO public.website_navigation_items (
                    institute_id, menu_id, parent_id, label, icon_name, link_type,
                    target_url, open_in_new_tab, show_on_desktop, show_on_mobile,
                    is_highlighted, is_visible, sort_order, metadata
                ) VALUES (
                    p_institute_id, v_tgt_menu_id, NULL, v_nav.label, v_nav.icon_name,
                    v_nav.link_type, v_nav.target_url, v_nav.open_in_new_tab,
                    v_nav.show_on_desktop, v_nav.show_on_mobile,
                    v_nav.is_highlighted, v_nav.is_visible, v_nav.sort_order, v_nav.metadata
                ) RETURNING id INTO v_tgt_nav_id;
            END IF;

            INSERT INTO _seed_nav_map (old_id, new_id) VALUES (v_nav.id, v_tgt_nav_id)
            ON CONFLICT (old_id) DO UPDATE SET new_id = EXCLUDED.new_id;
        END LOOP;

        -- Child nav items second
        FOR v_nav IN
            SELECT * FROM public.website_navigation_items
            WHERE menu_id = v_menu.id AND parent_id IS NOT NULL
            ORDER BY sort_order ASC, created_at ASC
        LOOP
            SELECT new_id INTO v_parent_mapped FROM _seed_nav_map WHERE old_id = v_nav.parent_id;
            IF v_parent_mapped IS NOT NULL THEN
                IF NOT EXISTS (
                    SELECT 1 FROM public.website_navigation_items
                    WHERE menu_id = v_tgt_menu_id
                      AND parent_id = v_parent_mapped
                      AND LOWER(COALESCE(target_url, '')) = LOWER(COALESCE(v_nav.target_url, ''))
                ) THEN
                    INSERT INTO public.website_navigation_items (
                        institute_id, menu_id, parent_id, label, icon_name, link_type,
                        target_url, open_in_new_tab, show_on_desktop, show_on_mobile,
                        is_highlighted, is_visible, sort_order, metadata
                    ) VALUES (
                        p_institute_id, v_tgt_menu_id, v_parent_mapped, v_nav.label, v_nav.icon_name,
                        v_nav.link_type, v_nav.target_url, v_nav.open_in_new_tab,
                        v_nav.show_on_desktop, v_nav.show_on_mobile,
                        v_nav.is_highlighted, v_nav.is_visible, v_nav.sort_order, v_nav.metadata
                    );
                END IF;
            END IF;
        END LOOP;
    END LOOP;

    -- -------------------------------------------------------------------------
    -- D. All 55+ Website Pages & Structured Editable Sections
    -- -------------------------------------------------------------------------
    FOR v_pg IN
        SELECT * FROM public.website_pages
        WHERE institute_id = p_template_institute_id AND campus_id IS NULL AND deleted_at IS NULL
        ORDER BY is_homepage DESC, slug ASC
    LOOP
        SELECT id INTO v_tgt_page_id
        FROM public.website_pages
        WHERE institute_id = p_institute_id
          AND campus_id IS NULL
          AND LOWER(slug) = LOWER(v_pg.slug)
          AND deleted_at IS NULL
        LIMIT 1;

        IF v_tgt_page_id IS NULL THEN
            INSERT INTO public.website_pages (
                institute_id, campus_id, slug, title, subtitle, page_group, layout_template,
                hero_image_url, is_homepage, is_system_page, workflow_status,
                seo_title, seo_description, seo_keywords, og_image_url, canonical_url,
                json_ld, sidebar_config, right_rail_config, published_at,
                hero_icon, eyebrow, metadata, page_type, is_visible, academic_session,
                indexing_enabled, og_title, og_description, robots_directive, target_keywords
            ) VALUES (
                p_institute_id, NULL, v_pg.slug,
                public.fn_public_localize_text_ctx(v_pg.title, v_ctx),
                public.fn_public_localize_text_ctx(v_pg.subtitle, v_ctx),
                v_pg.page_group, v_pg.layout_template,
                REPLACE(COALESCE(v_pg.hero_image_url, '/api/v1/public/media-asset/subpage_hero_campus.png'), 'campus_front_banner.png', 'subpage_hero_campus.png'),
                v_pg.is_homepage, v_pg.is_system_page, v_pg.workflow_status,
                public.fn_public_localize_text_ctx(v_pg.seo_title, v_ctx),
                public.fn_public_localize_text_ctx(v_pg.seo_description, v_ctx),
                v_pg.seo_keywords,
                v_pg.og_image_url,
                NULL,
                public.fn_public_localize_jsonb_ctx(COALESCE(v_pg.json_ld, '{}'::jsonb), v_ctx),
                public.fn_public_localize_jsonb_ctx(COALESCE(v_pg.sidebar_config, '{}'::jsonb), v_ctx),
                public.fn_public_localize_jsonb_ctx(COALESCE(v_pg.right_rail_config, '{}'::jsonb), v_ctx),
                COALESCE(v_pg.published_at, NOW()),
                v_pg.hero_icon,
                public.fn_public_localize_text_ctx(v_pg.eyebrow, v_ctx),
                public.fn_public_localize_jsonb_ctx(COALESCE(v_pg.metadata, '{}'::jsonb), v_ctx),
                v_pg.page_type, COALESCE(v_pg.is_visible, TRUE), v_pg.academic_session,
                COALESCE(v_pg.indexing_enabled, TRUE),
                public.fn_public_localize_text_ctx(v_pg.og_title, v_ctx),
                public.fn_public_localize_text_ctx(v_pg.og_description, v_ctx),
                v_pg.robots_directive, v_pg.target_keywords
            ) RETURNING id INTO v_tgt_page_id;
            v_pages_added := v_pages_added + 1;
        END IF;

        SELECT COUNT(*) INTO v_sec_cnt
        FROM public.website_page_sections
        WHERE page_id = v_tgt_page_id;

        IF v_sec_cnt = 0 THEN
            INSERT INTO public.website_page_sections (
                institute_id, page_id, section_type, title, config, style_config,
                is_visible, sort_order, schedule_start, schedule_end
            )
            SELECT
                p_institute_id,
                v_tgt_page_id,
                s.section_type,
                public.fn_public_localize_text_ctx(s.title, v_ctx),
                public.fn_public_localize_jsonb_ctx(COALESCE(s.config, '{}'::jsonb), v_ctx),
                COALESCE(s.style_config, '{}'::jsonb),
                s.is_visible,
                s.sort_order,
                s.schedule_start,
                s.schedule_end
            FROM public.website_page_sections s
            WHERE s.page_id = v_pg.id
            ORDER BY s.sort_order ASC, s.created_at ASC;
        ELSE
            -- Repair any empty skeleton sections created earlier by legacy 065 minimal seeder
            FOR v_sec IN
                SELECT * FROM public.website_page_sections WHERE page_id = v_pg.id ORDER BY sort_order ASC
            LOOP
                UPDATE public.website_page_sections tgt
                SET
                    title = CASE WHEN COALESCE(tgt.config, '{}'::jsonb) = '{}'::jsonb
                                 THEN public.fn_public_localize_text_ctx(v_sec.title, v_ctx)
                                 ELSE tgt.title END,
                    config = public.fn_public_localize_jsonb_ctx(COALESCE(v_sec.config, '{}'::jsonb), v_ctx),
                    style_config = CASE WHEN COALESCE(tgt.style_config, '{}'::jsonb) = '{}'::jsonb
                                        THEN COALESCE(v_sec.style_config, '{}'::jsonb)
                                        ELSE tgt.style_config END,
                    updated_at = NOW()
                WHERE tgt.page_id = v_tgt_page_id
                  AND tgt.section_type = v_sec.section_type
                  AND COALESCE(tgt.config, '{}'::jsonb) = '{}'::jsonb
                  AND COALESCE(v_sec.config, '{}'::jsonb) <> '{}'::jsonb;
            END LOOP;
        END IF;
    END LOOP;

    -- -------------------------------------------------------------------------
    -- E. News & Events Categories/Levels + Content Items + Child Metadata
    -- -------------------------------------------------------------------------
    PERFORM public.fn_news_events_seed_defaults(p_institute_id);

    FOR v_ci IN
        SELECT * FROM public.website_content_items
        WHERE institute_id = p_template_institute_id AND campus_id IS NULL AND deleted_at IS NULL
        ORDER BY content_type ASC, sort_order ASC, created_at ASC
    LOOP
        IF v_ci.slug IS NOT NULL AND BTRIM(v_ci.slug) <> '' THEN
            SELECT id INTO v_tgt_ci_id
            FROM public.website_content_items
            WHERE institute_id = p_institute_id
              AND content_type = v_ci.content_type
              AND LOWER(slug) = LOWER(v_ci.slug)
              AND deleted_at IS NULL
            LIMIT 1;
        ELSE
            SELECT id INTO v_tgt_ci_id
            FROM public.website_content_items
            WHERE institute_id = p_institute_id
              AND content_type = v_ci.content_type
              AND LOWER(title) = LOWER(v_ci.title)
              AND deleted_at IS NULL
            LIMIT 1;
        END IF;

        IF v_tgt_ci_id IS NULL THEN
            INSERT INTO public.website_content_items (
                institute_id, campus_id, content_type, category, slug, title, subtitle,
                summary, body_md, image_url, document_url, external_url, author_name,
                version_label, effective_date, expiry_date, is_featured, consent_verified,
                workflow_status, sort_order, metadata, published_at, tags,
                academic_session, seo_title, seo_description, views_count,
                short_description, instructions_html, featured_image_url, thumbnail_url,
                priority, show_as_new, publish_from, publish_until, posted_by_department,
                seo_keywords, seo_url, og_image_url, achievement_level, class_grade,
                image_alt, image_caption, competition_name, organizer, competition_date,
                venue, participation_details, position_rank, participants_count,
                achievement_highlights, principal_message_enabled, principal_name,
                principal_designation, principal_photo_url, principal_message
            ) VALUES (
                p_institute_id, NULL, v_ci.content_type, v_ci.category, v_ci.slug,
                public.fn_public_localize_text_ctx(v_ci.title, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.subtitle, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.summary, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.body_md, v_ctx),
                REPLACE(COALESCE(v_ci.image_url, ''), 'campus_front_banner.png', 'subpage_hero_campus.png'),
                v_ci.document_url, v_ci.external_url, v_ci.author_name,
                v_ci.version_label, v_ci.effective_date, v_ci.expiry_date,
                v_ci.is_featured, v_ci.consent_verified, v_ci.workflow_status,
                v_ci.sort_order,
                public.fn_public_localize_jsonb_ctx(COALESCE(v_ci.metadata, '{}'::jsonb), v_ctx),
                COALESCE(v_ci.published_at, NOW()), v_ci.tags,
                v_ci.academic_session,
                public.fn_public_localize_text_ctx(v_ci.seo_title, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.seo_description, v_ctx),
                0,
                public.fn_public_localize_text_ctx(v_ci.short_description, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.instructions_html, v_ctx),
                REPLACE(COALESCE(v_ci.featured_image_url, ''), 'campus_front_banner.png', 'subpage_hero_campus.png'),
                REPLACE(COALESCE(v_ci.thumbnail_url, ''), 'campus_front_banner.png', 'subpage_hero_campus.png'),
                v_ci.priority, v_ci.show_as_new, v_ci.publish_from, v_ci.publish_until,
                v_ci.posted_by_department, v_ci.seo_keywords, v_ci.seo_url, v_ci.og_image_url,
                v_ci.achievement_level, v_ci.class_grade,
                public.fn_public_localize_text_ctx(v_ci.image_alt, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.image_caption, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.competition_name, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.organizer, v_ctx),
                v_ci.competition_date,
                public.fn_public_localize_text_ctx(v_ci.venue, v_ctx),
                public.fn_public_localize_text_ctx(v_ci.participation_details, v_ctx),
                v_ci.position_rank, v_ci.participants_count,
                public.fn_public_localize_jsonb_ctx(COALESCE(v_ci.achievement_highlights, '[]'::jsonb), v_ctx),
                v_ci.principal_message_enabled, v_ci.principal_name,
                v_ci.principal_designation, v_ci.principal_photo_url,
                public.fn_public_localize_text_ctx(v_ci.principal_message, v_ctx)
            ) RETURNING id INTO v_tgt_ci_id;
            v_items_added := v_items_added + 1;
        END IF;

        IF v_ci.content_type = 'announcement' AND v_tgt_ci_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM public.cms_announcement_key_info WHERE announcement_id = v_tgt_ci_id) THEN
                INSERT INTO public.cms_announcement_key_info (institute_id, announcement_id, info_label, info_value, icon, sort_order)
                SELECT p_institute_id, v_tgt_ci_id, k.info_label, public.fn_public_localize_text_ctx(k.info_value, v_ctx), k.icon, k.sort_order
                FROM public.cms_announcement_key_info k
                WHERE k.announcement_id = v_ci.id
                ORDER BY k.sort_order ASC;
            END IF;
            IF NOT EXISTS (SELECT 1 FROM public.cms_announcement_attachments WHERE announcement_id = v_tgt_ci_id) THEN
                INSERT INTO public.cms_announcement_attachments (institute_id, announcement_id, media_asset_id, file_name, file_type, file_size_bytes, file_url, is_downloadable, sort_order)
                SELECT p_institute_id, v_tgt_ci_id, NULL, a.file_name, a.file_type, a.file_size_bytes, a.file_url, a.is_downloadable, a.sort_order
                FROM public.cms_announcement_attachments a
                WHERE a.announcement_id = v_ci.id
                ORDER BY a.sort_order ASC;
            END IF;
        ELSIF v_ci.content_type = 'achievement' AND v_tgt_ci_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM public.cms_achievement_documents WHERE achievement_id = v_tgt_ci_id) THEN
                INSERT INTO public.cms_achievement_documents (institute_id, achievement_id, media_asset_id, doc_type, file_name, file_type, file_size_bytes, file_url, is_downloadable, sort_order)
                SELECT p_institute_id, v_tgt_ci_id, NULL, d.doc_type, d.file_name, d.file_type, d.file_size_bytes, d.file_url, d.is_downloadable, d.sort_order
                FROM public.cms_achievement_documents d
                WHERE d.achievement_id = v_ci.id
                ORDER BY d.sort_order ASC;
            END IF;
            IF NOT EXISTS (SELECT 1 FROM public.cms_achievement_gallery WHERE achievement_id = v_tgt_ci_id) THEN
                INSERT INTO public.cms_achievement_gallery (institute_id, achievement_id, media_asset_id, media_kind, media_url, thumbnail_url, caption, alt_text, is_cover, consent_verified, sort_order)
                SELECT p_institute_id, v_tgt_ci_id, NULL, g.media_kind, g.media_url, g.thumbnail_url, g.caption, g.alt_text, g.is_cover, g.consent_verified, g.sort_order
                FROM public.cms_achievement_gallery g
                WHERE g.achievement_id = v_ci.id
                ORDER BY g.sort_order ASC;
            END IF;
        END IF;
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM public.cms_birthday_gallery WHERE institute_id = p_institute_id) THEN
        INSERT INTO public.cms_birthday_gallery (institute_id, campus_id, media_asset_id, title, caption, image_url, event_date, consent_verified, is_published, sort_order)
        SELECT p_institute_id, NULL, NULL, public.fn_public_localize_text_ctx(bg.title, v_ctx), public.fn_public_localize_text_ctx(bg.caption, v_ctx), bg.image_url, bg.event_date, bg.consent_verified, bg.is_published, bg.sort_order
        FROM public.cms_birthday_gallery bg
        WHERE bg.institute_id = p_template_institute_id AND bg.campus_id IS NULL;
    END IF;

    -- -------------------------------------------------------------------------
    -- F. Academic Programmes, Grade Levels, Facilities, Campus Life
    -- -------------------------------------------------------------------------
    INSERT INTO public.website_programmes (
        institute_id, campus_id, slug, name, board_curriculum, academic_level,
        duration, summary, description_md, subjects, learning_outcomes,
        eligibility, min_age_years, max_age_years, required_documents,
        image_url, brochure_url, linked_class_ids, is_featured, is_published, sort_order
    )
    SELECT
        p_institute_id, NULL, pr.slug, pr.name, pr.board_curriculum, pr.academic_level,
        pr.duration,
        public.fn_public_localize_text_ctx(pr.summary, v_ctx),
        public.fn_public_localize_text_ctx(pr.description_md, v_ctx),
        pr.subjects, pr.learning_outcomes, pr.eligibility,
        pr.min_age_years, pr.max_age_years, pr.required_documents,
        pr.image_url, pr.brochure_url, '{}'::uuid[], pr.is_featured, pr.is_published, pr.sort_order
    FROM public.website_programmes pr
    WHERE pr.institute_id = p_template_institute_id AND pr.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT 1 FROM public.website_programmes ex
          WHERE ex.institute_id = p_institute_id AND LOWER(ex.slug) = LOWER(pr.slug) AND ex.deleted_at IS NULL
      );

    INSERT INTO public.website_grades (
        institute_id, campus_id, slug, name, age_group, accent_color, icon_name,
        summary, description_md, subjects, learning_objectives, teaching_methodology,
        activities, assessment_approach, resources, image_url, linked_class_id,
        is_published, sort_order
    )
    SELECT
        p_institute_id, NULL, gr.slug, gr.name, gr.age_group, gr.accent_color, gr.icon_name,
        public.fn_public_localize_text_ctx(gr.summary, v_ctx),
        public.fn_public_localize_text_ctx(gr.description_md, v_ctx),
        gr.subjects, gr.learning_objectives, gr.teaching_methodology,
        gr.activities, gr.assessment_approach, gr.resources, gr.image_url, NULL,
        gr.is_published, gr.sort_order
    FROM public.website_grades gr
    WHERE gr.institute_id = p_template_institute_id AND gr.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT 1 FROM public.website_grades ex
          WHERE ex.institute_id = p_institute_id AND LOWER(ex.slug) = LOWER(gr.slug) AND ex.deleted_at IS NULL
      );

    INSERT INTO public.website_facilities (
        institute_id, campus_id, campus_facility_id, slug, category, title, subtitle,
        summary, description_md, highlights, safety_notes, image_url, gallery_urls,
        virtual_tour_url, is_featured, is_published, sort_order, metadata
    )
    SELECT
        p_institute_id, NULL, NULL, fa.slug, fa.category,
        public.fn_public_localize_text_ctx(fa.title, v_ctx),
        public.fn_public_localize_text_ctx(fa.subtitle, v_ctx),
        public.fn_public_localize_text_ctx(fa.summary, v_ctx),
        public.fn_public_localize_text_ctx(fa.description_md, v_ctx),
        public.fn_public_localize_jsonb_ctx(COALESCE(fa.highlights, '[]'::jsonb), v_ctx),
        public.fn_public_localize_text_ctx(fa.safety_notes, v_ctx),
        fa.image_url, fa.gallery_urls, fa.virtual_tour_url,
        fa.is_featured, fa.is_published, fa.sort_order,
        public.fn_public_localize_jsonb_ctx(COALESCE(fa.metadata, '{}'::jsonb), v_ctx)
    FROM public.website_facilities fa
    WHERE fa.institute_id = p_template_institute_id AND fa.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT 1 FROM public.website_facilities ex
          WHERE ex.institute_id = p_institute_id AND LOWER(ex.slug) = LOWER(fa.slug) AND ex.deleted_at IS NULL
      );

    INSERT INTO public.website_campus_life_items (
        institute_id, campus_id, section_type, category, sub_type, title, summary,
        description_md, coordinator_name, schedule_text, eligibility, achievements,
        impact_stats, image_url, gallery_urls, is_featured, is_published, sort_order, metadata
    )
    SELECT
        p_institute_id, NULL, cl.section_type, cl.category, cl.sub_type,
        public.fn_public_localize_text_ctx(cl.title, v_ctx),
        public.fn_public_localize_text_ctx(cl.summary, v_ctx),
        public.fn_public_localize_text_ctx(cl.description_md, v_ctx),
        cl.coordinator_name, cl.schedule_text, cl.eligibility,
        public.fn_public_localize_jsonb_ctx(COALESCE(cl.achievements, '[]'::jsonb), v_ctx),
        cl.impact_stats, cl.image_url, cl.gallery_urls,
        cl.is_featured, cl.is_published, cl.sort_order,
        public.fn_public_localize_jsonb_ctx(COALESCE(cl.metadata, '{}'::jsonb), v_ctx)
    FROM public.website_campus_life_items cl
    WHERE cl.institute_id = p_template_institute_id AND cl.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT 1 FROM public.website_campus_life_items ex
          WHERE ex.institute_id = p_institute_id
            AND ex.section_type = cl.section_type
            AND LOWER(ex.title) = LOWER(public.fn_public_localize_text_ctx(cl.title, v_ctx))
            AND ex.deleted_at IS NULL
      );

    -- -------------------------------------------------------------------------
    -- G. Galleries & Gallery Media
    -- -------------------------------------------------------------------------
    FOR v_alb IN
        SELECT * FROM public.website_gallery_albums
        WHERE institute_id = p_template_institute_id AND deleted_at IS NULL
        ORDER BY sort_order ASC, created_at ASC
    LOOP
        SELECT id INTO v_tgt_alb_id
        FROM public.website_gallery_albums
        WHERE institute_id = p_institute_id AND LOWER(slug) = LOWER(v_alb.slug) AND deleted_at IS NULL
        LIMIT 1;

        IF v_tgt_alb_id IS NULL THEN
            INSERT INTO public.website_gallery_albums (
                institute_id, campus_id, event_id, slug, title, category,
                academic_session, description, cover_image_url, is_featured,
                is_published, sort_order
            ) VALUES (
                p_institute_id, NULL, NULL, v_alb.slug,
                public.fn_public_localize_text_ctx(v_alb.title, v_ctx),
                v_alb.category, v_alb.academic_session,
                public.fn_public_localize_text_ctx(v_alb.description, v_ctx),
                v_alb.cover_image_url, v_alb.is_featured, v_alb.is_published, v_alb.sort_order
            ) RETURNING id INTO v_tgt_alb_id;
        END IF;

        IF NOT EXISTS (SELECT 1 FROM public.website_gallery_media WHERE album_id = v_tgt_alb_id) THEN
            INSERT INTO public.website_gallery_media (
                institute_id, album_id, media_asset_id, media_type, media_url,
                thumbnail_url, caption, alt_text, consent_verified, sort_order
            )
            SELECT
                p_institute_id, v_tgt_alb_id, NULL, gm.media_type, gm.media_url,
                gm.thumbnail_url, gm.caption, gm.alt_text, gm.consent_verified, gm.sort_order
            FROM public.website_gallery_media gm
            WHERE gm.album_id = v_alb.id
            ORDER BY gm.sort_order ASC;
        END IF;
    END LOOP;

    -- -------------------------------------------------------------------------
    -- H. Dynamic Forms & Form Fields
    -- -------------------------------------------------------------------------
    FOR v_frm IN
        SELECT * FROM public.website_form_definitions
        WHERE institute_id = p_template_institute_id
        ORDER BY created_at ASC
    LOOP
        SELECT id INTO v_tgt_frm_id
        FROM public.website_form_definitions
        WHERE institute_id = p_institute_id AND LOWER(slug) = LOWER(v_frm.slug)
        LIMIT 1;

        IF v_tgt_frm_id IS NULL THEN
            INSERT INTO public.website_form_definitions (
                institute_id, slug, title, description, submit_label, success_message,
                notification_email, is_active, form_type, campus_id, is_multi_step,
                captcha_enabled, consent_required, submission_limit, redirect_url, workflow_status
            ) VALUES (
                p_institute_id, v_frm.slug, v_frm.title,
                public.fn_public_localize_text_ctx(v_frm.description, v_ctx),
                v_frm.submit_label,
                public.fn_public_localize_text_ctx(v_frm.success_message, v_ctx),
                COALESCE(NULLIF(BTRIM(v_frm.notification_email), ''), v_email),
                v_frm.is_active, v_frm.form_type, NULL, v_frm.is_multi_step,
                v_frm.captcha_enabled, v_frm.consent_required, v_frm.submission_limit,
                v_frm.redirect_url, v_frm.workflow_status
            ) RETURNING id INTO v_tgt_frm_id;
        END IF;

        IF NOT EXISTS (SELECT 1 FROM public.website_form_fields WHERE form_id = v_tgt_frm_id) THEN
            INSERT INTO public.website_form_fields (
                form_id, field_key, label, field_type, placeholder, options,
                is_required, sort_order, help_text, default_value, width_cols,
                min_length, max_length, min_value, max_value, error_message,
                conditional_logic, step_number, icon_name
            )
            SELECT
                v_tgt_frm_id, ff.field_key, ff.label, ff.field_type, ff.placeholder,
                ff.options, ff.is_required, ff.sort_order, ff.help_text,
                ff.default_value, ff.width_cols, ff.min_length, ff.max_length,
                ff.min_value, ff.max_value, ff.error_message, ff.conditional_logic,
                ff.step_number, ff.icon_name
            FROM public.website_form_fields ff
            WHERE ff.form_id = v_frm.id
            ORDER BY ff.sort_order ASC;
        END IF;
    END LOOP;

    -- -------------------------------------------------------------------------
    -- I. Media Folders & Default Public Media Assets (only if institute has 0)
    -- -------------------------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM public.media_folders WHERE institute_id = p_institute_id) THEN
        FOR v_fld IN
            SELECT * FROM public.media_folders WHERE institute_id = p_template_institute_id AND parent_id IS NULL ORDER BY sort_order ASC, created_at ASC
        LOOP
            INSERT INTO public.media_folders (institute_id, parent_id, name, slug, sort_order)
            VALUES (p_institute_id, NULL, v_fld.name, v_fld.slug, v_fld.sort_order)
            RETURNING id INTO v_tgt_fld_id;
            INSERT INTO _seed_folder_map (old_id, new_id) VALUES (v_fld.id, v_tgt_fld_id);
        END LOOP;

        FOR v_fld IN
            SELECT * FROM public.media_folders WHERE institute_id = p_template_institute_id AND parent_id IS NOT NULL ORDER BY sort_order ASC, created_at ASC
        LOOP
            SELECT new_id INTO v_fld_parent FROM _seed_folder_map WHERE old_id = v_fld.parent_id;
            INSERT INTO public.media_folders (institute_id, parent_id, name, slug, sort_order)
            VALUES (p_institute_id, v_fld_parent, v_fld.name, v_fld.slug, v_fld.sort_order)
            RETURNING id INTO v_tgt_fld_id;
            INSERT INTO _seed_folder_map (old_id, new_id) VALUES (v_fld.id, v_tgt_fld_id);
        END LOOP;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.media_assets WHERE institute_id = p_institute_id AND deleted_at IS NULL) THEN
        INSERT INTO public.media_assets (
            institute_id, campus_id, folder_id, file_name, storage_path, public_url,
            mime_type, file_size_bytes, width_px, height_px, alt_text, caption, tags,
            is_public, consent_required, consent_verified, dimensions_label, media_group,
            sha256_hash, thumbnail_url, webp_url
        )
        SELECT
            p_institute_id, NULL,
            (SELECT m.new_id FROM _seed_folder_map m WHERE m.old_id = ma.folder_id LIMIT 1),
            ma.file_name, ma.storage_path, ma.public_url, ma.mime_type,
            ma.file_size_bytes, ma.width_px, ma.height_px, ma.alt_text, ma.caption,
            ma.tags, ma.is_public, ma.consent_required, ma.consent_verified,
            ma.dimensions_label, ma.media_group, NULL, ma.thumbnail_url, ma.webp_url
        FROM public.media_assets ma
        WHERE ma.institute_id = p_template_institute_id AND ma.deleted_at IS NULL;
    END IF;

    -- -------------------------------------------------------------------------
    -- J. Default Events, Admission Docs & Fee Structure (only if empty)
    -- -------------------------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM public.events WHERE institute_id = p_institute_id) THEN
        INSERT INTO public.events (
            institute_id, title, description, event_date, event_time, time_label,
            venue, banner_url, category, is_registration_open
        )
        SELECT
            p_institute_id,
            public.fn_public_localize_text_ctx(ev.title, v_ctx),
            public.fn_public_localize_text_ctx(ev.description, v_ctx),
            ev.event_date, ev.event_time, ev.time_label, ev.venue,
            ev.banner_url, ev.category, ev.is_registration_open
        FROM public.events ev
        WHERE ev.institute_id = p_template_institute_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.admission_document_requirements WHERE institute_id = p_institute_id) THEN
        INSERT INTO public.admission_document_requirements (
            institute_id, programme_id, grade_label, doc_code, doc_label,
            description, allowed_mimes, max_size_mb, is_mandatory, sort_order
        )
        SELECT
            p_institute_id, NULL, dr.grade_label, dr.doc_code, dr.doc_label,
            dr.description, dr.allowed_mimes, dr.max_size_mb, dr.is_mandatory, dr.sort_order
        FROM public.admission_document_requirements dr
        WHERE dr.institute_id = p_template_institute_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.student_fee_structures WHERE institute_id = p_institute_id) THEN
        INSERT INTO public.student_fee_structures (
            institute_id, fee_name, fee_type, class_grade, billing_cycle, amount,
            description, is_mandatory, status, section_name, frequency_type,
            due_day_of_cycle, grace_period_days, late_fine_amount, late_fine_type,
            is_refundable, academic_year
        )
        SELECT
            p_institute_id, fs.fee_name, fs.fee_type, fs.class_grade, fs.billing_cycle,
            fs.amount, fs.description, fs.is_mandatory, fs.status, fs.section_name,
            fs.frequency_type, fs.due_day_of_cycle, fs.grace_period_days,
            fs.late_fine_amount, fs.late_fine_type, fs.is_refundable, fs.academic_year
        FROM public.student_fee_structures fs
        WHERE fs.institute_id = p_template_institute_id;
    END IF;

    -- Mark full website defaults seeded
    UPDATE public.website_cms_settings
    SET integrations_config = jsonb_set(COALESCE(integrations_config, '{}'::jsonb), '{full_website_seeded_v1}', 'true'::jsonb),
        updated_at = NOW()
    WHERE institute_id = p_institute_id AND campus_id IS NULL;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'pages_added', v_pages_added,
        'content_items_added', v_items_added
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Upgrade fn_website_seed_defaults & fn_public_ensure_seeded
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_website_seed_defaults(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_res JSONB;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'institute_id required');
    END IF;

    v_res := public.fn_website_clone_template_defaults(p_institute_id);
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);
    PERFORM public.fn_cms_seed_all_page_sections(p_institute_id);
    PERFORM public.fn_cms_ensure_default_forms(p_institute_id);
    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_ensure_seeded(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_seeded BOOLEAN := FALSE;
    v_page_cnt INTEGER := 0;
    v_has_core BOOLEAN := FALSE;
BEGIN
    SELECT COALESCE((integrations_config ->> 'full_website_seeded_v1')::boolean, FALSE)
    INTO v_seeded
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;

    IF v_seeded THEN
        SELECT COUNT(*) INTO v_page_cnt
        FROM public.website_pages
        WHERE institute_id = p_institute_id AND deleted_at IS NULL;

        IF v_page_cnt >= 10 THEN
            RETURN jsonb_build_object('success', TRUE, 'already_seeded', TRUE);
        END IF;
    END IF;

    -- Also verify core pages exist before skipping
    SELECT (
        EXISTS(SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'home' AND deleted_at IS NULL)
        AND EXISTS(SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'about' AND deleted_at IS NULL)
        AND EXISTS(SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'academics' AND deleted_at IS NULL)
        AND EXISTS(SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'admissions' AND deleted_at IS NULL)
        AND EXISTS(SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'facilities' AND deleted_at IS NULL)
        AND EXISTS(SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'contact' AND deleted_at IS NULL)
    ) INTO v_has_core;

    IF v_seeded AND v_has_core THEN
        RETURN jsonb_build_object('success', TRUE, 'already_seeded', TRUE);
    END IF;

    RETURN public.fn_website_seed_defaults(p_institute_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Trigger on public.institutes so ANY created institute auto-seeds website
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_trg_institutes_auto_seed_website()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NEW.id IS NOT NULL AND NEW.deleted_at IS NULL THEN
        PERFORM public.fn_website_seed_defaults(NEW.id);
    END IF;
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING '[fn_trg_institutes_auto_seed_website] warning for %: %', NEW.id, SQLERRM;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_institutes_auto_seed_website ON public.institutes;
CREATE TRIGGER trg_institutes_auto_seed_website
    AFTER INSERT ON public.institutes
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_trg_institutes_auto_seed_website();

-- -----------------------------------------------------------------------------
-- 4. Also invoke fn_website_seed_defaults inside onboarding SPs explicitly
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_onboard_create_institute_record(
    p_institute_id uuid,
    p_name text,
    p_address text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text,
    p_board text DEFAULT 'CBSE'::text,
    p_subscription_status text DEFAULT 'active'::text,
    p_subscription_tier text DEFAULT 'premium'::text,
    p_pricing_model text DEFAULT 'per_student'::text,
    p_pricing_rate numeric DEFAULT 10.0,
    p_max_students integer DEFAULT 2000,
    p_owner_name text DEFAULT NULL::text,
    p_owner_email text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
BEGIN
    INSERT INTO public.institutes (
        id, name, address, phone, board,
        subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date,
        pricing_model, pricing_rate, max_students,
        owner_name, owner_email, send_renewal_reminders
    ) VALUES (
        p_institute_id, TRIM(p_name), p_address, p_phone, COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'),
        COALESCE(NULLIF(TRIM(p_subscription_status), ''), 'active'),
        COALESCE(NULLIF(TRIM(p_subscription_tier), ''), 'premium'),
        NOW(), NOW() + INTERVAL '365 days',
        COALESCE(NULLIF(TRIM(p_pricing_model), ''), 'per_student'),
        COALESCE(p_pricing_rate, 10.0),
        COALESCE(p_max_students, 2000),
        p_owner_name, LOWER(TRIM(COALESCE(p_owner_email, ''))), TRUE
    );

    INSERT INTO public.inventory_stores (
        institute_id, store_code, store_name, location, department_name, is_active
    ) VALUES (
        p_institute_id, 'STR-MAIN', 'Main Campus Store', 'Main Campus', 'Administration', TRUE
    ) ON CONFLICT DO NOTHING;

    PERFORM public.fn_website_seed_defaults(p_institute_id);

    RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_onboard_rollback_institute(p_institute_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
BEGIN
    DELETE FROM public.events WHERE institute_id = p_institute_id;
    DELETE FROM public.student_fee_structures WHERE institute_id = p_institute_id;
    DELETE FROM public.admission_document_requirements WHERE institute_id = p_institute_id;
    DELETE FROM public.media_assets WHERE institute_id = p_institute_id;
    DELETE FROM public.media_folders WHERE institute_id = p_institute_id;
    DELETE FROM public.inventory_stores WHERE institute_id = p_institute_id;
    DELETE FROM public.institute_mail_subscriptions WHERE institute_id = p_institute_id;
    DELETE FROM public.profiles WHERE institute_id = p_institute_id;
    DELETE FROM public.institutes WHERE id = p_institute_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_register_institute_and_invite(
    p_name text,
    p_institute_code text,
    p_address text,
    p_phone text,
    p_institute_email text,
    p_board text,
    p_admin_name text,
    p_admin_email text,
    p_admin_phone text,
    p_plan_code text,
    p_billing_cycle text,
    p_custom_domain text,
    p_branding jsonb,
    p_academic_config jsonb,
    p_feature_overrides jsonb,
    p_invitation_token_hash text,
    p_actor_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_institute_id UUID := gen_random_uuid();
    v_partner_id UUID := p_partner_id;
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_inv_id UUID;
    v_clean_code TEXT;
    v_clean_domain TEXT;
    v_clean_owner_email TEXT;
    v_conflict_id UUID;
    v_conflict_active BOOLEAN;
    v_conflict_deleted TIMESTAMPTZ;
    v_conflict_status TEXT;
    v_domain_res JSONB;
    v_ov JSONB;
BEGIN
    IF v_partner_id IS NULL AND p_actor_id IS NOT NULL THEN
        SELECT pu.partner_id INTO v_partner_id FROM public.platform_users pu WHERE pu.id = p_actor_id LIMIT 1;
    END IF;

    IF NULLIF(TRIM(p_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Institute name is required');
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.institutes
        WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name))
          AND deleted_at IS NULL
          AND ((v_partner_id IS NULL AND partner_id IS NULL) OR partner_id = v_partner_id)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'An institute with this name already exists in your organization');
    END IF;

    v_clean_owner_email := LOWER(TRIM(COALESCE(p_admin_email, '')));
    IF v_clean_owner_email = '' OR v_clean_owner_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'A valid primary admin email is required');
    END IF;

    v_clean_code := COALESCE(NULLIF(UPPER(TRIM(p_institute_code)), ''), 'INS-' || UPPER(SUBSTRING(REPLACE(v_institute_id::text, '-', '') FROM 1 FOR 6)));
    IF EXISTS (SELECT 1 FROM public.institutes WHERE UPPER(TRIM(institute_code)) = v_clean_code AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute code already exists');
    END IF;

    v_clean_domain := NULLIF(LOWER(REGEXP_REPLACE(REGEXP_REPLACE(SPLIT_PART(SPLIT_PART(REGEXP_REPLACE(TRIM(COALESCE(p_custom_domain, '')), '^https?://', '', 'i'), '/', 1), '?', 1), ':\d+$', ''), '\.+$', '')), '');
    IF v_clean_domain IS NOT NULL THEN
        IF v_clean_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Enter a valid custom domain (e.g. portal.institute.edu)');
        END IF;
        SELECT d.id, d.is_active, s.deleted_at, LOWER(COALESCE(s.subscription_status, 'active'))
        INTO v_conflict_id, v_conflict_active, v_conflict_deleted, v_conflict_status
        FROM public.institute_domains d
        LEFT JOIN public.institutes s ON s.id = d.institute_id
        WHERE LOWER(TRIM(d.domain)) = v_clean_domain
        LIMIT 1;
        IF v_conflict_id IS NOT NULL
           AND COALESCE(v_conflict_active, FALSE) IS TRUE
           AND v_conflict_deleted IS NULL
           AND COALESCE(v_conflict_status, 'active') NOT IN ('terminated', 'cancelled', 'archived') THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" is already bound to another active institution', v_clean_domain));
        END IF;
    END IF;

    SELECT * INTO v_plan FROM public.subscription_plans WHERE LOWER(code) = LOWER(COALESCE(p_plan_code, 'premium')) LIMIT 1;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE COALESCE(plan_type, 'erp') = 'erp' ORDER BY sort_order NULLS LAST LIMIT 1;
    END IF;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans ORDER BY sort_order NULLS LAST LIMIT 1;
    END IF;

    IF LOWER(COALESCE(p_billing_cycle, 'trial')) = 'trial' THEN
        v_status := 'trial';
        v_trial_end := NOW() + make_interval(days => GREATEST(COALESCE(v_plan.trial_days, 14), 1));
        v_period_end := v_trial_end;
    ELSIF LOWER(p_billing_cycle) = 'monthly' THEN
        v_status := 'active';
        v_period_end := NOW() + INTERVAL '30 days';
    ELSE
        v_status := 'active';
        v_period_end := NOW() + INTERVAL '365 days';
    END IF;

    INSERT INTO public.institutes (
        id, name, institute_code, institute_email, address, phone, board, custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by, partner_id
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), v_clean_owner_email,
        NOW(), p_actor_id, v_partner_id
    );

    INSERT INTO public.institute_subscriptions (
        institute_id, plan_id, plan_code, billing_cycle, status,
        trial_starts_at, trial_ends_at, current_period_start, current_period_end,
        grace_period_days, unit_price, created_by
    )
    VALUES (
        v_institute_id, v_plan.id, COALESCE(v_plan.code, 'premium'),
        COALESCE(LOWER(p_billing_cycle), 'trial'), v_status,
        CASE WHEN v_status = 'trial' THEN NOW() ELSE NULL END, v_trial_end,
        NOW(), v_period_end, COALESCE(v_plan.grace_period_days, 7),
        CASE WHEN LOWER(p_billing_cycle) = 'monthly' THEN COALESCE(v_plan.price_per_month, 0) ELSE COALESCE(v_plan.price_per_year, 0) END,
        p_actor_id
    )
    RETURNING id INTO v_sub_id;

    INSERT INTO public.institute_storage_usage (institute_id, quota_mb)
    VALUES (v_institute_id, COALESCE(v_plan.max_storage_mb, 5120))
    ON CONFLICT (institute_id) DO NOTHING;

    IF v_clean_domain IS NOT NULL THEN
        v_domain_res := public.fn_platform_domain_upsert(
            v_institute_id,
            v_clean_domain,
            'admin',
            TRUE,
            TRUE,
            TRUE,
            p_actor_id,
            NULL
        );
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RAISE EXCEPTION USING MESSAGE = COALESCE(v_domain_res->>'error', 'Invalid or conflicting custom domain'), ERRCODE = 'P0001';
        END IF;
    END IF;

    IF p_feature_overrides IS NOT NULL AND jsonb_typeof(p_feature_overrides) = 'array' THEN
        FOR v_ov IN SELECT * FROM jsonb_array_elements(p_feature_overrides) LOOP
            INSERT INTO public.institute_feature_overrides (institute_id, feature_key, is_enabled, limit_override, reason, updated_by)
            VALUES (
                v_institute_id,
                v_ov->>'feature_key',
                (v_ov->>'is_enabled')::boolean,
                NULLIF(v_ov->>'limit_override', '')::int,
                COALESCE(v_ov->>'reason', 'Initial onboarding configuration'),
                p_actor_id
            )
            ON CONFLICT (institute_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_override = EXCLUDED.limit_override;
        END LOOP;
    END IF;

    INSERT INTO public.institute_admin_invitations (
        institute_id, email, full_name, phone, role_name, invitation_token_hash, expires_at, invited_by
    )
    VALUES (
        v_institute_id, v_clean_owner_email, TRIM(p_admin_name), p_admin_phone, 'admin',
        p_invitation_token_hash, NOW() + INTERVAL '72 hours', p_actor_id
    )
    RETURNING id INTO v_inv_id;

    INSERT INTO public.subscription_events (institute_id, subscription_id, event_type, new_plan, new_status, actor_id, reason)
    VALUES (v_institute_id, v_sub_id, 'created', COALESCE(v_plan.code, 'premium'), v_status, p_actor_id, 'Institute registered & activation invite issued');

    -- Ensure complete default public website + CMS setup exists immediately for this tenant
    PERFORM public.fn_website_seed_defaults(v_institute_id);

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_institute_id,
        'institute_code', v_clean_code,
        'subscription_id', v_sub_id,
        'invitation_id', v_inv_id,
        'status', v_status,
        'partner_id', v_partner_id
    );
EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', SQLERRM);
END;
$function$;

-- -----------------------------------------------------------------------------
-- 5. Idempotent Backfill for ALL Existing Institutes (preserves customizations)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
    v_rec RECORD;
BEGIN
    -- Mark template institute itself as full_website_seeded_v1
    UPDATE public.website_cms_settings
    SET integrations_config = jsonb_set(COALESCE(integrations_config, '{}'::jsonb), '{full_website_seeded_v1}', 'true'::jsonb),
        updated_at = NOW()
    WHERE institute_id = '11111111-1111-1111-1111-111111111111'::uuid AND campus_id IS NULL;

    FOR v_rec IN
        SELECT id FROM public.institutes
        WHERE deleted_at IS NULL
          AND id <> '11111111-1111-1111-1111-111111111111'::uuid
        ORDER BY created_at ASC
    LOOP
        PERFORM public.fn_website_seed_defaults(v_rec.id);
    END LOOP;
END $$;

COMMIT;
