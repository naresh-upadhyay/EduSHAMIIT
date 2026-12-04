-- ============================================================================
-- Migration 642: Complete RBAC Catalog Seed (Modules, Screens, Tabs, Features,
--                CRUD, Scopes) & Existing Role Backfill
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Helper to seed a Screen + Module + CRUD + Tabs + Features idempotently
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.seed_screen(
    p_portal TEXT,
    p_pillar TEXT,
    p_module_id TEXT,
    p_module_name TEXT,
    p_screen_key TEXT,
    p_screen_label TEXT,
    p_route TEXT,
    p_has_crud BOOLEAN DEFAULT TRUE,
    p_tabs TEXT[] DEFAULT ARRAY[]::text[],
    p_features TEXT[] DEFAULT ARRAY[]::text[],
    p_scopes TEXT[] DEFAULT ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT','CLASS_SECTION','ASSIGNED','SELF']::text[],
    p_order INT DEFAULT 0
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_mod_key TEXT := p_module_id || '.access';
    v_scr_key TEXT := p_module_id || '.screen.' || p_screen_key || '.view';
    v_tab TEXT;
    v_tab_id TEXT;
    v_tab_label TEXT;
    v_feat TEXT;
    v_parts TEXT[];
    v_f_id TEXT;
    v_f_label TEXT;
    v_f_sens BOOLEAN;
    v_crud TEXT;
    v_i INT := 0;
BEGIN
    -- Ensure module exists in public.modules too (so Module Toggle & RBAC stay aligned)
    INSERT INTO public.modules (id, name, description, icon, screens, endpoints, is_enabled, category)
    VALUES (p_module_id, p_module_name, p_module_name || ' module', 'widgets', '[]'::jsonb, '[]'::jsonb, TRUE, p_pillar)
    ON CONFLICT (id) DO NOTHING;

    -- 1. Module access entry
    INSERT INTO public.rbac_permission_catalog (
        permission_key, module_id, module_name, portal, pillar, screen_key,
        resource_type, action, label, route_pattern, parent_key, display_order, available_scopes
    ) VALUES (
        v_mod_key, p_module_id, p_module_name, p_portal, p_pillar, p_screen_key,
        'MODULE', 'access', p_module_name || ' Access', p_route, NULL, p_order, p_scopes
    ) ON CONFLICT (permission_key) DO UPDATE SET
        module_name = EXCLUDED.module_name,
        portal = EXCLUDED.portal,
        pillar = EXCLUDED.pillar,
        available_scopes = EXCLUDED.available_scopes;

    -- 2. Screen visibility entry
    INSERT INTO public.rbac_permission_catalog (
        permission_key, module_id, module_name, portal, pillar, screen_key,
        resource_type, action, label, route_pattern, parent_key, display_order, available_scopes
    ) VALUES (
        v_scr_key, p_module_id, p_module_name, p_portal, p_pillar, p_screen_key,
        'SCREEN', 'view', p_screen_label, p_route, v_mod_key, p_order + 1, p_scopes
    ) ON CONFLICT (permission_key) DO UPDATE SET
        label = EXCLUDED.label,
        route_pattern = EXCLUDED.route_pattern,
        parent_key = EXCLUDED.parent_key,
        available_scopes = EXCLUDED.available_scopes;

    -- 3. CRUD entries
    IF p_has_crud THEN
        FOREACH v_crud IN ARRAY ARRAY['create', 'read', 'update', 'delete'] LOOP
            v_i := v_i + 1;
            INSERT INTO public.rbac_permission_catalog (
                permission_key, module_id, module_name, portal, pillar, screen_key,
                resource_type, action, label, route_pattern, parent_key, display_order,
                is_sensitive, available_scopes
            ) VALUES (
                p_module_id || '.screen.' || p_screen_key || '.' || v_crud,
                p_module_id, p_module_name, p_portal, p_pillar, p_screen_key,
                'CRUD', v_crud, INITCAP(v_crud), p_route, v_scr_key, p_order + 10 + v_i,
                (v_crud = 'delete'), p_scopes
            ) ON CONFLICT (permission_key) DO UPDATE SET
                label = EXCLUDED.label,
                parent_key = EXCLUDED.parent_key,
                available_scopes = EXCLUDED.available_scopes;
        END LOOP;
    END IF;

    -- 4. Tabs & Sub-Tabs ("tab_key:Label")
    v_i := 0;
    FOREACH v_tab IN ARRAY p_tabs LOOP
        v_i := v_i + 1;
        v_parts := string_to_array(v_tab, ':');
        v_tab_id := v_parts[1];
        v_tab_label := COALESCE(v_parts[2], INITCAP(REPLACE(v_tab_id, '_', ' ')));
        INSERT INTO public.rbac_permission_catalog (
            permission_key, module_id, module_name, portal, pillar, screen_key, tab_key,
            resource_type, action, label, route_pattern, parent_key, display_order, available_scopes
        ) VALUES (
            p_module_id || '.screen.' || p_screen_key || '.tab.' || v_tab_id || '.view',
            p_module_id, p_module_name, p_portal, p_pillar, p_screen_key, v_tab_id,
            'TAB', 'view', v_tab_label, p_route, v_scr_key, p_order + 30 + v_i, p_scopes
        ) ON CONFLICT (permission_key) DO UPDATE SET
            label = EXCLUDED.label,
            parent_key = EXCLUDED.parent_key,
            available_scopes = EXCLUDED.available_scopes;
    END LOOP;

    -- 5. Special Features ("feature_key:Label:sensitive_bool")
    v_i := 0;
    FOREACH v_feat IN ARRAY p_features LOOP
        v_i := v_i + 1;
        v_parts := string_to_array(v_feat, ':');
        v_f_id := v_parts[1];
        v_f_label := COALESCE(v_parts[2], INITCAP(REPLACE(v_f_id, '_', ' ')));
        v_f_sens := COALESCE(v_parts[3], 'false') = 'true';
        INSERT INTO public.rbac_permission_catalog (
            permission_key, module_id, module_name, portal, pillar, screen_key, feature_key,
            resource_type, action, label, route_pattern, parent_key, display_order, is_sensitive, available_scopes
        ) VALUES (
            p_module_id || '.feature.' || v_f_id,
            p_module_id, p_module_name, p_portal, p_pillar, p_screen_key, v_f_id,
            'FEATURE', v_f_id, v_f_label, p_route, v_scr_key, p_order + 70 + v_i, v_f_sens, p_scopes
        ) ON CONFLICT (permission_key) DO UPDATE SET
            label = EXCLUDED.label,
            is_sensitive = EXCLUDED.is_sensitive,
            parent_key = EXCLUDED.parent_key,
            available_scopes = EXCLUDED.available_scopes;
    END LOOP;
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Seed Every Module, Screen, Tab & Feature (Admin, Driver, Academic, Shared)
-- ----------------------------------------------------------------------------
DO $$
BEGIN
    -- === PLATFORM CROSS-TENANT ===
    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','platform','Platform Controls','main','Platform Controls','/admin/dashboard',FALSE,
        ARRAY[]::text[],
        ARRAY['switch_institution:Switch / View All Institutions:true','bypass_module_toggles:Bypass Global/School Module Toggles:true'],
        ARRAY['ALL_INSTITUTES']::text[], 10);

    -- === EXECUTIVE HUB (ADMIN & DRIVER) ===
    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','dashboard','Executive Dashboard','main','Executive Dashboard','/admin/dashboard',FALSE,
        ARRAY[]::text[],
        ARRAY['export_brief:Export Executive Brief:false','campus_filter:Switch Campus Filter:false','action_triage:View Action Triage:false','system_pulse:View Platform Pulse:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 100);

    PERFORM pg_temp.seed_screen('DRIVER','Transportation & Fleet','driver_portal','Driver Portal','dashboard','Driver Dashboard','/driver/dashboard',FALSE,
        ARRAY['stops_all:Stops (All)','stops_upcoming:Stops (Upcoming)','stops_completed:Stops (Completed)','boarding_to_pick:Boarding (To Pick)','boarding_on_board:Boarding (On Board)','boarding_dropped:Boarding (Dropped)'],
        ARRAY['start_end_trip:Start / End Trip:false','mark_boarding:Mark Student Boarding:false','trigger_sos:Trigger SOS Alert:false'],
        ARRAY['ASSIGNED','SELF']::text[], 120);

    PERFORM pg_temp.seed_screen('DRIVER','Transportation & Fleet','driver_portal','Driver Portal','timetable','Driver Timetable','/driver/timetable',FALSE,
        ARRAY[]::text[], ARRAY[]::text[], ARRAY['ASSIGNED','SELF']::text[], 140);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','work_management','Work Management','main','Work Management','/admin/work',TRUE,
        ARRAY['board:Board','list:List','backlog:Backlog','sprints:Sprints','team:Team','sprint_retrospective:Sprint Retrospective','sprint_capacity:Sprint Capacity','drawer_details:Item Details Drawer','drawer_comments:Item Comments','drawer_activity:Item Activity','drawer_links:Item Links'],
        ARRAY['manage_sprints:Start / Complete Sprints:false','override_retrospective:Edit / Delete Any Retrospective:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','ASSIGNED','SELF']::text[], 160);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','calendar','Calendar & Schedules','main','Universal Calendar','/admin/calendar',TRUE,
        ARRAY['month:Month View','week:Week View','day:Day View','agenda:Agenda View','timeline:Timeline View'],
        ARRAY['manage_attendees:Manage Event Attendees:false','override_any_event:Edit / Delete Any Event:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT','CLASS_SECTION','SELF']::text[], 180);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','chat_messaging','Messages','main','Messages & Calls','/admin/messaging',TRUE,
        ARRAY['all:All Chats','direct:Direct Chats','groups:Group Chats'],
        ARRAY['create_group:Create Group Chat:false','manage_group_admins:Manage Group Admins:false','start_call:Start Audio/Video Call:false','send_attachments:Send File Attachments:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','SELF']::text[], 200);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','ai_chat','AI Chat','main','Shami AI Assistant','/admin/ai-chat',TRUE,
        ARRAY[]::text[],
        ARRAY['voice_input:Voice Input:false','tts:Text-to-Speech Playback:false','erp_tools:Execute ERP AI Tools:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','SELF']::text[], 220);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','documents','My Documents','main','Documents Drive','/admin/documents',TRUE,
        ARRAY['all:All Documents','my:My Documents','shared:Shared With Me','recent:Recent','starred:Starred','trash:Trash'],
        ARRAY['share:Share Documents:false','permanent_delete:Permanent Delete from Trash:true','manage_folders:Create / Rename Folders:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','SELF']::text[], 240);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','alerts_notifications','Alerts & Notifications','main','Alerts & Notifications','/admin/alerts-notifications',TRUE,
        ARRAY['all:All Alerts','unread:Unread','critical:Critical','warning:Warning','info:Info','resolved:Resolved'],
        ARRAY['mark_read:Mark Read / Unread:false','resolve_alert:Resolve Alerts:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','SELF']::text[], 260);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','emergency_sos','Emergency SOS Center','main','Emergency SOS Center','/admin/emergency',TRUE,
        ARRAY[]::text[],
        ARRAY['live_monitor:Live SOS Monitor:false','trigger_sos:Trigger SOS Broadcast:true','resolve_alert:Resolve Emergency Alert:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','SELF']::text[], 280);

    PERFORM pg_temp.seed_screen('ADMIN','Executive Hub','my_profile','My Profile','main','My Profile & Security','/admin/my-profile',TRUE,
        ARRAY['personal:Personal Info','professional:Professional Info','documents:Documents','security_2fa:2FA Security','sessions:Active Sessions','activity:Activity Logs'],
        ARRAY['manage_2fa:Configure 2FA:false','export_gdpr:Export Personal Data:false','revoke_session:Revoke Sessions:false'],
        ARRAY['SELF']::text[], 300);

    -- === ACADEMIC & CAMPUS (ADMIN) ===
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','admissions','New Admissions','main','Admissions Requests','/admin/admissions',TRUE,
        ARRAY[]::text[],
        ARRAY['approve_reject:Approve / Reject Admissions:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 400);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','classes','Classes & Facilities','main','Classes, Sections & Subjects','/admin/classes',TRUE,
        ARRAY['classes:Classes','sections:Sections','subjects:Subjects','rooms:Rooms'],
        ARRAY['assign_teachers:Assign Class & Subject Teachers:false','assign_students:Assign Students:false','bulk_transfer:Bulk Import / Export:true','archive:Archive Classes:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT','CLASS_SECTION']::text[], 420);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','attendance','Attendance Hub','main','Attendance Hub','/admin/attendance',TRUE,
        ARRAY['daily:Daily Attendance','staff:Staff Attendance','leaves:Leave & Permissions','bulk:Bulk Operations','insights:Attendance Insights','settings:Settings'],
        ARRAY['mark_attendance:Mark Student Attendance:false','override_locked:Override Locked Day:true','approve_leave:Approve / Reject Leaves:false','bulk_import:Bulk Import Attendance:true','export:Export Reports:false','edit_settings:Edit Attendance Settings:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT','CLASS_SECTION','SELF']::text[], 440);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','live_classes','Live Class Management','main','Live Classes & Broadcast','/admin/live-classes',TRUE,
        ARRAY['join_conduct:Join & Conduct','recordings:Recordings','whiteboard:White Board','broadcast_live:Live Streaming','broadcast_scheduled:Scheduled Broadcasts','broadcast_past:Past Streams','broadcast_analytics:Stream Analytics','broadcast_settings:Stream Settings'],
        ARRAY['host_control:Host & Moderate Classroom:false','record_manage:Manage & Delete Recordings:false','whiteboard_edit:Collaborative Whiteboard Edit:false','stream_rtmp:Manage RTMP Destinations:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','CLASS_SECTION','SELF']::text[], 460);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','library_catalog','Library Management','main','Library Management','/admin/library',TRUE,
        ARRAY['books:Books Catalog','members:Members','issue_return:Issue / Return','requests:Requests'],
        ARRAY['issue_return:Issue / Return Books:false','collect_fines:Collect Fines:false','approve_requests:Approve / Process Requests:false','digital_access:Digital Library Reader:false','bulk_ops:Bulk Library Import/Export:true','export:Export Library Data:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','SELF']::text[], 480);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','hostel_mgmt','Hostel Management','main','Hostel Management','/admin/hostel',TRUE,
        ARRAY['overview:Overview','rooms:Rooms & Allocation','students:Hostel Students','staff:Staff Management','fees:Fees & Billing','leave_outing:Leave & Outing','complaints:Complaints','reports:Reports'],
        ARRAY['allocate_transfer:Allocate / Release / Transfer Beds:false','mess_night_attendance:Mess Menu & Night Attendance:false','billing_concessions:Hostel Billing & Concessions:true','approve_gatepass:Approve Gate Pass & Outing:false','resolve_complaints:Assign & Resolve Complaints:false','bulk_ops:Bulk Hostel Operations:true','export:Export Hostel Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','SELF']::text[], 500);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','visitors','Visitors Management','main','Visitors Management','/admin/visitors',TRUE,
        ARRAY['all:All Visitors','scheduled:Scheduled Visitors','blacklisted:Blacklisted Visitors'],
        ARRAY['checkin_checkout:Check-In / Check-Out QR Scan:false','approve_reject:Approve / Reject Appointments:false','print_pass:Print Gate Pass:false','blacklist_manage:Blacklist / Lift Restrictions:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 520);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','inventory','Inventory Management','main','Inventory Management','/admin/inventory',TRUE,
        ARRAY['stock:Stock Overview','transactions:Recent Transactions','purchase_orders:Purchase Orders','sales_orders:Sales Orders'],
        ARRAY['stock_adjust:Receive / Issue / Adjust Stock:false','reverse_transaction:Reverse Transactions:true','approve_po_so:Approve Purchase & Sales Orders:false','bulk_ops:Bulk Inventory Operations:true','export:Export Inventory:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 540);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','campus','Campus Management','main','Campus, Facilities & IoT','/admin/campus',TRUE,
        ARRAY['buildings_rooms:Buildings & Rooms','facilities:Facilities','space_booking:Space Booking','maintenance:Maintenance','safety_compliance:Safety & Compliance','device_management:Device Management & Control','utilities:Utilities & Services','reports:Reports','device_registry:Devices Registry','device_live_control:Devices Live Control','device_groups:Device Groups','device_types:Device Types & Profiles','device_locations:Locations Mapping','device_energy:Energy Usage','device_automations:Automations','device_scenes:Scenes & Presets','device_schedules:Schedules','device_health:Health Diagnostics','device_access_acl:Device Access Permissions','device_audit:Device Audit Logs','device_import_export:Device Import/Export','device_integrations:Device Integrations'],
        ARRAY['approve_booking:Approve Space Bookings:false','work_orders:Manage Maintenance Work Orders:false','safety_drills:Manage Safety Drills & Incidents:false','iot_live_control:Control Live IoT Devices:true','iot_automations:Manage Automations & Scenes:true','device_access_acl:Manage Device Access Permissions:true','bulk_ops:Bulk Campus Operations:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 560);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','lms','Learning Management System (LMS)','home','LMS Home','/admin/lms',TRUE,
        ARRAY['general:General','class_section:Class / Section','subject:Subject'],
        ARRAY['enroll:Enroll in Courses:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION','SELF']::text[], 580);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','lms','Learning Management System (LMS)','studio','LMS Teacher Studio','/admin/lms/studio',TRUE,
        ARRAY['content_management:Content Management','content_health:Content Health','content_library:Content Library','question_bank:Question Bank','paper_builder:Paper / Quiz Builder','assignments:Assignments','enrolments:Enrolments','discussions:Discussions','xp_achievements:XP & Achievements','settings:Studio Settings'],
        ARRAY['publish_course:Publish / Archive Courses:false','grade_assignments:Grade Submissions:false','manage_xp_rules:Configure Course XP Rules:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION','SELF']::text[], 600);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','lms','Learning Management System (LMS)','reports','LMS Progress & Reports','/admin/lms/reports',FALSE,
        ARRAY['course_progress:Course Progress','student_progress:Student Progress','module_progress:Module Progress','assignments:Assignment Reports','quizzes:Quiz Reports','engagement:Engagement & Activity','certificates:Completion & Certificates'],
        ARRAY['export_reports:Export LMS Reports:false','issue_certificates:Issue / Revoke Certificates:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION','SELF']::text[], 620);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','lms','Learning Management System (LMS)','course_detail','LMS Course Viewer','/admin/lms/courses/:id',TRUE,
        ARRAY['overview:Overview','qa_discussions:Q&A / Discussions','resources:Resources','notes:Notes'],
        ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION','SELF']::text[], 640);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exams Management','list','Exams Directory','/admin/exams',TRUE,
        ARRAY['all:All Exams','upcoming:Upcoming','ongoing:Ongoing','completed:Completed'],
        ARRAY['print_pdf:Export Exam Paper PDF:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','CLASS_SECTION']::text[], 660);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','create_edit','Create / Edit Exam','/admin/exams/create',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 680);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','question_bank','Question Bank','/admin/exams/question-bank',TRUE, ARRAY[]::text[], ARRAY['import_questions:Import Questions:true','export_questions:Export Questions:false'], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 700);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','paper_builder','Exam Paper Builder','/admin/exams/paper-builder',TRUE, ARRAY['student_copy:Student Copy','marking_scheme:Teacher Marking Scheme'], ARRAY['export_pdf:Export PDF:false'], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 720);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','instructions','Exam Instructions','/admin/exams/instructions',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION','SELF']::text[], 730);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','take','Take Exam Runner','/admin/exams/take',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','SELF']::text[], 740);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','assign','Assign Exam','/admin/exams/assign/:id',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 750);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','monitor','Live Exam Monitoring','/admin/exams/monitor/:id',FALSE, ARRAY[]::text[], ARRAY['force_submit:Force Submit Candidate:true','send_warning:Send Proctor Warning:false'], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 760);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','evaluate','Manual Evaluation','/admin/exams/evaluate/:id',TRUE, ARRAY['students:Students','questions:Questions','grade:Grade'], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 770);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','publish','Publish Exam Results','/admin/exams/publish/:id',FALSE, ARRAY[]::text[], ARRAY['publish_scores:Publish Final Scores:true'], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 780);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','analytics','Exam Analytics','/admin/exams/analytics/:id',FALSE, ARRAY['top_performers:Top Performers','needs_support:Needs Support'], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION']::text[], 790);
    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','exam_system','Exam System','review','Exam Review Ecosystem','/admin/exams/review/:id',FALSE, ARRAY['question_review:Question Review','summary:Summary & Analysis','topic_performance:Topic Wise Performance','learning_resources:Learning Resources'], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE','CLASS_SECTION','SELF']::text[], 800);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','results_assessment','Results & Assessment','main','Results & Assessment','/admin/results-assessment',TRUE,
        ARRAY['evaluation:Evaluation','gradebook:Gradebook','moderation:Moderation & Approval','results_reports:Results & Reports','publish:Publish Results','revaluation:Revaluation / Appeal','analysis:Analysis & Insights','settings:Settings','studio:Reports & Templates Studio','studio_library:Studio - Template Library','studio_builder:Studio - Template Builder','studio_themes:Studio - Theme Studio','studio_layout:Studio - Layout & Components','studio_data_binding:Studio - Data Binding','studio_assignment:Studio - Template Assignment','studio_versions:Studio - Version History','studio_approval:Studio - Approval & Publishing','studio_print_pdf:Studio - Print & PDF Settings','studio_analytics:Studio - Template Analytics','studio_settings:Studio - Template Settings'],
        ARRAY['enter_marks:Enter & Save Marks:false','moderate:Moderate Scores:true','approve:Approve Results & Templates:true','publish:Publish Results & Templates:true','handle_appeals:Process Revaluation Appeals:false','bulk_pdf:Generate Bulk Report Card PDFs:false','export:Export Assessment Data:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT','CLASS_SECTION','SELF']::text[], 820);

    PERFORM pg_temp.seed_screen('ADMIN','Academic & Campus','leaderboard_xp','Leaderboard & XP','main','Leaderboard & XP','/admin/leaderboard-xp',TRUE,
        ARRAY['overview:Overview','leaderboard:Leaderboard','competitions:Competitions','goals:Goals & OKRs','achievements:Achievements','rewards:Rewards','analytics:Analytics','settings:Settings'],
        ARRAY['award_xp:Award XP Points:false','reverse_xp:Reverse XP Transactions:true','approve_rewards:Approve & Fulfill Rewards:false','manage_rules:Manage XP Rules & Settings:true','export:Export XP Analytics:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','CLASS_SECTION','SELF']::text[], 840);

    -- === TRANSPORTATION & FLEET (ADMIN) ===
    PERFORM pg_temp.seed_screen('ADMIN','Transportation & Fleet','bus_tracking','Bus Tracking & Fleet','live_dashboard','Live Tracking Dashboard','/admin/vehicle-dashboard',FALSE,
        ARRAY['map:Live Map View','alerts:Fleet Alerts'],
        ARRAY['resolve_alerts:Resolve Fleet Alerts:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 900);

    PERFORM pg_temp.seed_screen('ADMIN','Transportation & Fleet','bus_tracking','Bus Tracking & Fleet','vehicles','Fleet Management','/admin/fleet',TRUE,
        ARRAY['overview:Overview','vehicles:Vehicles','categories:Vehicle Categories','documents:Vehicle Documents'],
        ARRAY['fuel_maintenance:Log Fuel & Maintenance:false','bulk_ops:Bulk Fleet Import/Export:true','export:Export Fleet Data:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 920);

    PERFORM pg_temp.seed_screen('ADMIN','Transportation & Fleet','bus_tracking','Bus Tracking & Fleet','drivers','Driver Management','/admin/driver-management',TRUE,
        ARRAY['driver_list:Driver List','licenses:License & Documents','performance:Performance','training:Training','violations:Violations'],
        ARRAY['log_violations:Log Incidents & Violations:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 940);

    PERFORM pg_temp.seed_screen('ADMIN','Transportation & Fleet','bus_tracking','Bus Tracking & Fleet','routes','Route Management','/admin/route-management',TRUE,
        ARRAY['overview:Overview','routes:Route Management','live_tracking:Live Tracking','reports:Route Reports','stops:Stops','passenger_assignment:Passenger Assignment'],
        ARRAY['geofencing:Manage Geofences:false','assign_passengers:Assign Students / Passengers:false','bulk_ops:Bulk Route Import/Export:true','export:Export Route Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 960);

    -- === HUMAN RESOURCES & ROLES (ADMIN) ===
    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','users','User Management','main','User Directory & Onboarding','/admin/users',TRUE,
        ARRAY[]::text[],
        ARRAY['lock_unlock:Lock / Unlock Users:true','reset_password:Reset User Passwords:true','bulk_status_delete:Bulk Status / Delete Users:true','bulk_import:Bulk Import Users (CSV/XLSX):true','export:Export Users:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT']::text[], 1000);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','staff_payroll','Staff & Payroll','staff_registry','Staff Registry','/admin/staff',TRUE,
        ARRAY[]::text[],
        ARRAY['export:Export Staff Registry:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT']::text[], 1020);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','hr_suite','HR Suite','overview','HR Overview','/admin/hr/overview',FALSE,
        ARRAY[]::text[], ARRAY['export:Export HR Overview Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT']::text[], 1040);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','hr_suite','HR Suite','recruitment','Recruitment & ATS','/admin/hr/recruitment',TRUE,
        ARRAY['jobs:Job Openings','candidates:Candidates','interviews:Interviews','assessments:Assessments','offers:Offers','documents:Candidate Documents','timeline:Timeline & History'],
        ARRAY['schedule_interviews:Schedule & Score Interviews:false','issue_offers:Create & Send Job Offers:true','hire:Hire Candidate:true','export:Export Recruitment CSV:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT']::text[], 1060);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','hr_suite','HR Suite','onboarding','Employee Onboarding','/admin/hr/onboarding',TRUE,
        ARRAY['overview:Overview','documents:Documents','tasks:Checklist Tasks','joining:Joining Details','communication:Communication','activity:Activity Log'],
        ARRAY['send_reminders:Send Onboarding Reminders:false','complete_onboarding:Complete Onboarding & Activate:true','export:Export Onboarding CSV:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT']::text[], 1080);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','hr_suite','HR Suite','training','Training & Learning','/admin/hr/training',TRUE,
        ARRAY['all:All Programs','completed:Completed','in_progress:In Progress','upcoming:Upcoming'],
        ARRAY['assign_employees:Assign Employees to Training:false','mark_attendance:Mark Session Attendance:false','issue_certificates:Issue Training Certificates:false','export:Export Training CSV:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','SELF']::text[], 1100);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','hr_suite','HR Suite','policies','Policies & Documents','/admin/hr/policies',TRUE,
        ARRAY['policies:Policies','documents:HR Documents','templates:Templates','expiring_soon:Expiring Soon','my_acknowledgements:My Acknowledgements'],
        ARRAY['publish_policy:Publish / Archive Policies:true','request_acknowledgements:Request Staff Acknowledgements:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','SELF']::text[], 1120);

    PERFORM pg_temp.seed_screen('ADMIN','Human Resources & Roles','roles_permissions','Roles & Permissions','main','Roles Management','/admin/roles',TRUE,
        ARRAY['roles:Roles Directory','hierarchy:Role Hierarchy','assign_permissions:Assign Permissions','drafted_permissions:Drafted Permissions','user_overrides:User Permission Overrides'],
        ARRAY['publish:Publish Draft Permissions:true','clone:Clone Roles:false','simulate:Simulate Role Access:false','rollback:Rollback Role Version:true','manage_overrides:Manage User Overrides:true','export_pdf:Export Hierarchy PDF:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1140);

    -- === FINANCE & OPERATIONS (ADMIN) ===
    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','fee_management','Fee & Payroll Management','student_fees','Student Fee Management','/admin/student-fees',TRUE,
        ARRAY['all_fees:All Fees','paid:Paid','partial:Partial','pending:Pending','overdue:Overdue','advance_credit:Advance / Credit','fee_structure:Fee Structure','invoices:Invoices','payments:Payments'],
        ARRAY['generate_invoices:Generate & Schedule Invoices:false','collect_payments:Collect Payments & Receipts:false','refunds:Process Refunds:true','concessions:Apply Concessions & Penalties:true','send_reminders:Send Fee Reminders:false','bulk_ops:Bulk Fee Import/Export:true','export:Export Fee Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','CLASS_SECTION']::text[], 1200);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','staff_payroll','Staff & Payroll','staff_salary','Staff Salary Management','/admin/staff-salary',TRUE,
        ARRAY['all_staff:All Staff','paid:Paid','pending:Pending','on_hold:On Hold','salary_structures:Salary Structures','monthly_payslips:Monthly Payslips','salary_advances:Salary Advances'],
        ARRAY['process_payroll:Process Monthly Payroll:true','hold_release_payout:Hold / Release Salary Payout:true','salary_advances:Approve / Settle Advances:true','bulk_ops:Bulk Payroll Import/Export:true','export:Export Payroll Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT']::text[], 1220);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','fee_management','Fee & Payroll Management','finance_suite','Financial Suite','/admin/finance',TRUE,
        ARRAY[]::text[], ARRAY[]::text[], ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1240);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','fee_management','Fee & Payroll Management','fee_defaulters','Fee Defaulters','/admin/defaulters',FALSE,
        ARRAY[]::text[], ARRAY['send_reminder:Send Defaulter Reminders:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 1260);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','notices','Announcements & Notices','main','Universal Notices & Message Queue','/admin/announcements',TRUE,
        ARRAY['all:All Notices','my:My Notices','school:School Notices','department:Department Notices','drafts:Drafts','scheduled:Scheduled','pending_approval:Pending Approval','expired:Expired','message_queue:Message Queue','archived:Archived'],
        ARRAY['publish_approve:Publish / Approve Notices:true','pin:Pin Notices:false','manage_categories:Manage Notice Categories:false','send_mq:Send / Retry / Cancel Message Queue:true','manage_mq_config:Manage Channel Quotas & Rate Limits:true','bulk_upload:Bulk Import Notices:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','CLASS_SECTION','SELF']::text[], 1280);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','it_support','IT Support Helpdesk','main','IT Support Tickets','/admin/support',TRUE,
        ARRAY[]::text[],
        ARRAY['reply:Reply to Tickets:false','assign:Assign Tickets:false','close_ticket:Close / Resolve Tickets:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','ASSIGNED','SELF']::text[], 1300);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','live_chat','Live Chat & AI Support','main','Live Chat & AI Support','/admin/live-chat',TRUE,
        ARRAY['conversations:Conversations','visitors:Visitors','ai_assistant:AI Assistant','agents_teams:Agents & Teams','automation:Automation','reports:Reports','widget_setup:Widget & Setup','auto_assignment:Auto Assignment','canned_responses:Canned Responses','knowledge_base:Knowledge Base','settings:Settings','audit_log:Audit Log'],
        ARRAY['reply:Reply & Join Visitor Chats:false','ai_handover:Trigger AI Handover / Summary:false','assign_agent:Assign Agent / Team:false','block_visitor:Block / Unblock Visitors:true','manage_agents_teams:Configure Support Agents & Teams:true','manage_kb_canned:Manage KB & Canned Responses:false','export:Export Transcripts & Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','ASSIGNED']::text[], 1320);

    PERFORM pg_temp.seed_screen('ADMIN','Finance & Operations','contact_management','Contact Management','main','Contact Queries Desk','/admin/contact-queries',TRUE,
        ARRAY['inbox:Contact Inbox','departments_subjects:Departments & Subjects','channels:Contact Channels','office_locations:Office Locations','auto_replies:Auto Replies','help_center:Help Center & Preview','settings:Settings','reports:Reports & Analytics','audit_log:Audit Log'],
        ARRAY['reply:Reply to Enquiries:false','internal_notes:Add Internal Notes:false','assign:Assign Agent / Department:false','bulk_actions:Bulk Status & Assignment:true','manage_sla:Manage SLA & Escalation Rules:true','export:Export Enquiries & Reports:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','ASSIGNED']::text[], 1340);

    -- === SECURITY & COMPLIANCE (ADMIN) ===
    PERFORM pg_temp.seed_screen('ADMIN','Security & Compliance','biometric_gate','Biometric Gate','main','Gate Scanner Log','/admin/gate-scanner',TRUE,
        ARRAY[]::text[], ARRAY['simulate_scan:Simulate Gate Scan:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS']::text[], 1400);

    PERFORM pg_temp.seed_screen('ADMIN','Security & Compliance','security_controls','Security & Controls','main','Security & Controls','/admin/system-control',TRUE,
        ARRAY[]::text[], ARRAY['toggle_switches:Modify Security Controls:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1420);

    PERFORM pg_temp.seed_screen('ADMIN','Security & Compliance','audit_logs','Security Audit Logs','main','Security Audit Logs','/admin/audit-log',FALSE,
        ARRAY[]::text[], ARRAY['inspect_diff:Inspect Payload Diff:false','export:Export Audit Logs:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1440);

    -- === SYSTEM ADMINISTRATION & DEV (ADMIN) ===
    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','schools_tenants','Schools Directory','main','Schools & Tenants Directory','/admin/schools',TRUE,
        ARRAY['tenants:Tenants Directory','mail_configs:Mail Configs','subscription_plans:Subscription Plans'],
        ARRAY['onboard_school:Onboard New Institute:true','approve_suspend:Approve / Suspend / Activate Schools:true','manage_mail_smtp:Manage Tenant Mail Servers:true','manage_plans:CRUD Subscription Plans:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1500);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','system_config','System Config','main','System Configuration','/admin/config',TRUE,
        ARRAY['general:General Settings','security:Security','email_sms:Email & SMS','modules:Modules','appearance:Appearance','payments:Payments','integrations:Integrations','backup_restore:Backup & Restore','advanced:Advanced','login_page:Login Page','footer:Footer Settings','pay_general:Payments - General','pay_upi:Payments - UPI Accounts','pay_bank:Payments - Bank Accounts','pay_direct:Payments - Direct Transfer','pay_bridge:Payments - Payment Bridge','pay_qr:Payments - QR & Behaviour','pay_receipts:Payments - Receipts & Alerts','pay_security:Payments - Security & Roles','pay_reports:Payments - Reports & Audit'],
        ARRAY['payment_gateway_keys:Manage Payment Gateways & Keys:true','backup_restore:Trigger Backup & Restore:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1520);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','modules_mgmt','Module Management','main','Module Management','/admin/modules',TRUE,
        ARRAY['all_modules:All Modules','categories:Module Categories','assign_modules:Assign Modules','requests:Module Requests'],
        ARRAY['toggle_global:Toggle Global Modules:true','toggle_per_school:Toggle School Modules:true','approve_requests:Approve Module Requests:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1540);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','infra_monitor','Infra Monitor','main','Infrastructure Monitor','/admin/infra',FALSE,
        ARRAY['metrics:Metrics','services:Services','console:Console'],
        ARRAY['control_services:Start / Stop / Restart Services:true','terminal_run:Run Infra Terminal Commands:true'],
        ARRAY['ALL_INSTITUTES']::text[], 1560);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','lookups','Lookup Management','main','Lookup Management','/admin/lookups',TRUE,
        ARRAY['all:All Keys','active:Active','inactive:Inactive','system:System Keys','custom:Custom Keys'],
        ARRAY['bulk_import:Bulk Import Lookups:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1580);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','ai_insights','AI Smart Insights','main','AI Smart Insights','/admin/insights',FALSE,
        ARRAY[]::text[], ARRAY['insights_chat:Interactive Insights Chat:false'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1600);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','sms_gateway','API Gateway & SMS','main','API Gateway Console','/admin/apis',TRUE,
        ARRAY[]::text[], ARRAY['simulate_traffic:Simulate Gateway Traffic:true'],
        ARRAY['ALL_INSTITUTES','INSTITUTE']::text[], 1620);

    PERFORM pg_temp.seed_screen('ADMIN','System Administration & Dev','vault_secrets','Vault Secrets','main','Vault Secrets Manager','/admin/vault',TRUE,
        ARRAY['secrets:Secrets List','versions:Version History'],
        ARRAY['decrypt_copy_secret:Decrypt & Copy Secret Values:true'],
        ARRAY['ALL_INSTITUTES']::text[], 1640);

    -- === ACADEMIC PORTAL: STUDENT & TEACHER ===
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','dashboard','Student Dashboard','/student/dashboard',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2000);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','lms','Student LMS Home','/student/lms',FALSE, ARRAY['general:General','class_section:Class/Section','subject:Subject'], ARRAY[]::text[], ARRAY['SELF']::text[], 2010);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','lms_course','Student LMS Course','/student/lms/courses/:id',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2020);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','calendar','Student Calendar & Timetable','/student/calendar',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2030);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','results','Student Results','/student/results',FALSE, ARRAY['overview:Overview','exams:Exams','homeworks:Homeworks','official_portal:Official Portal'], ARRAY['submit_appeal:Submit Revaluation Appeal:false'], ARRAY['SELF']::text[], 2040);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','fees','Student Fees','/student/fees',FALSE, ARRAY['pending:Pending','paid:Paid','all:All','receipts:Receipts'], ARRAY['pay_online:Pay Fees Online:false','download_receipt:Download Receipt PDF:false'], ARRAY['SELF']::text[], 2050);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','notices','Student Notices','/student/notices',FALSE, ARRAY['all:All Notices','school:School Notices','class:Class / Grade','past:Past Notices'], ARRAY[]::text[], ARRAY['SELF']::text[], 2060);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','homework','Student Homework','/student/homework',FALSE, ARRAY[]::text[], ARRAY['submit_homework:Submit Homework:false'], ARRAY['SELF']::text[], 2070);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','transport','Student Bus Tracking','/student/transport',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2080);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','attendance','Student Attendance','/student/attendance',FALSE, ARRAY['calendar:Calendar','subjects:Subjects','logs:Logs'], ARRAY[]::text[], ARRAY['SELF']::text[], 2090);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','achievements','Student Achievements & XP','/student/achievements',FALSE, ARRAY['overview:Overview','leaderboard:Leaderboard','competitions:Competitions','goals:Goals','achievements:Achievements','rewards:Rewards'], ARRAY['redeem_reward:Redeem XP Rewards:false'], ARRAY['SELF']::text[], 2100);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','profile','Student Profile','/student/profile',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2110);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','leave','Student Leave Application','/student/leave-application',TRUE, ARRAY['upcoming:Upcoming','past:Past Leaves'], ARRAY[]::text[], ARRAY['SELF']::text[], 2120);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','library','Student Library','/student/library',FALSE, ARRAY['books:Books','issue_return:Issue/Return','requests:Requests'], ARRAY[]::text[], ARRAY['SELF']::text[], 2130);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','courses','Student Courses','/student/courses',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2140);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','course_details','Student Course Details','/student/courses/:courseId/details',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2150);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','notifications','Student Notifications','/student/notifications',FALSE, ARRAY['all:All','unread:Unread','read:Read'], ARRAY[]::text[], ARRAY['SELF']::text[], 2160);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','live_classes','Student Live Classes','/student/live-classes',FALSE, ARRAY['overview:Overview','chapters:Chapters','resources:Resources','notes:Notes'], ARRAY['join_live_class:Join Live Class:false'], ARRAY['SELF']::text[], 2170);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','messaging','Student Messaging','/student/messaging',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2180);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','settings','Student Settings','/student/settings',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2190);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','exams','Student Exams Portal','/student/exams',FALSE, ARRAY[]::text[], ARRAY['take_exam:Start & Submit Exam:false','review_exam:Review Past Exams:false'], ARRAY['SELF']::text[], 2200);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','ai_chat','Student AI Chat','/student/ai-chat',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2210);
    PERFORM pg_temp.seed_screen('ACADEMIC','Student Portal','academic_student_portal','Student Portal','documents','Student Documents','/student/documents',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2220);

    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','dashboard','Teacher Dashboard','/teacher/dashboard',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2300);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','calendar','Teacher Calendar & Timetable','/teacher/calendar',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2310);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','attendance','Teacher Attendance','/teacher/attendance',TRUE, ARRAY[]::text[], ARRAY['mark_attendance:Mark Class Attendance:false'], ARRAY['CLASS_SECTION','SELF']::text[], 2320);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','homework','Teacher Homework','/teacher/homework',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2330);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','gradebook','Teacher Gradebook','/teacher/gradebook',TRUE, ARRAY['homework:Homework Assignments','exams:Exam Grades'], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2340);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','results_assessment','Teacher Results & Assessment','/teacher/results-assessment',TRUE, ARRAY['evaluation:Evaluation','gradebook:Gradebook'], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2350);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','classes','Teacher My Classes','/teacher/my-classes',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2360);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','course_details','Teacher Course Materials','/teacher/courses/:courseId/details',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2370);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','hostel','Teacher Hostel View','/teacher/hostel',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CAMPUS','SELF']::text[], 2380);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','library','Teacher Library','/teacher/library',FALSE, ARRAY['books:Books','issue_return:Issue/Return','requests:Requests'], ARRAY[]::text[], ARRAY['SELF']::text[], 2390);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','lms','Teacher LMS Studio & Reports','/teacher/lms',TRUE, ARRAY['studio:Teacher Studio','reports:Reports Hub'], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2400);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','achievements','Teacher Achievements & XP','/teacher/achievements',TRUE, ARRAY[]::text[], ARRAY['award_xp:Award Student XP:false'], ARRAY['CLASS_SECTION','SELF']::text[], 2410);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','notices','Teacher Notices','/teacher/notices',TRUE, ARRAY['all:All Notices','my:My Notices','drafts:Drafts','scheduled:Scheduled','pending_approval:Pending Approval'], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2420);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','profile','Teacher Profile','/teacher/profile',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2430);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','exams','Teacher Exams & Question Bank','/teacher/exams',TRUE, ARRAY[]::text[], ARRAY['monitor:Live Monitoring:false','evaluate:Manual Evaluation:false','publish:Publish Exam Result:true'], ARRAY['CLASS_SECTION','SELF']::text[], 2440);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','leave','Teacher Leave','/teacher/leave',TRUE, ARRAY['upcoming:Upcoming','past:Past Leaves'], ARRAY[]::text[], ARRAY['SELF']::text[], 2450);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','salary','Teacher Salary & Advances','/teacher/salary',FALSE, ARRAY['payslips:Payslips','advances:Salary Advance'], ARRAY[]::text[], ARRAY['SELF']::text[], 2460);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','submissions','Teacher Homework Submissions','/teacher/submissions',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','SELF']::text[], 2470);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','notifications','Teacher Notifications','/teacher/notifications',FALSE, ARRAY['all:All','unread:Unread','read:Read'], ARRAY[]::text[], ARRAY['SELF']::text[], 2480);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','live_classes','Teacher Live Classes','/teacher/live-classes',TRUE, ARRAY[]::text[], ARRAY['host_live_class:Host & Record Live Class:false'], ARRAY['CLASS_SECTION','SELF']::text[], 2490);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','student_directory','Teacher Student Directory','/teacher/student-directory',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['CLASS_SECTION','INSTITUTE']::text[], 2500);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','settings','Teacher Settings','/teacher/settings',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2510);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','ai_chat','Teacher AI Chat','/teacher/ai-chat',FALSE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2520);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','documents','Teacher Documents','/teacher/documents',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2530);
    PERFORM pg_temp.seed_screen('ACADEMIC','Teacher Portal','academic_teacher_portal','Teacher Portal','messaging','Teacher Messaging','/teacher/messaging',TRUE, ARRAY[]::text[], ARRAY[]::text[], ARRAY['SELF']::text[], 2540);

    -- === SHARED MEDIA ===
    PERFORM pg_temp.seed_screen('SHARED','Shared Media','live_classes','Live Classes','live_room','Video Meeting / Live Room','/meet/:meetingRef',FALSE, ARRAY[]::text[], ARRAY['host_controls:Host Audio/Video/Screenshare Controls:false'], ARRAY['INSTITUTE','CLASS_SECTION','SELF']::text[], 2600);
END $$;

-- ----------------------------------------------------------------------------
-- 3. Backfill rbac_role_permissions for All Existing 27 Roles (Zero Regression)
-- ----------------------------------------------------------------------------
-- Org-chart hierarchy (parent_role_id) stays intact, while built-in domain
-- roles default inherit_permissions = FALSE so e.g. Student/Teacher/HR do not
-- accidentally inherit Principal/Admin powers unless explicitly opted-in.
UPDATE public.app_roles
SET inherit_permissions = FALSE
WHERE LOWER(name) <> 'super_admin' AND school_id IS NULL;

DO $$
DECLARE
    v_role RECORD;
    v_perm TEXT;
    v_scope TEXT;
    v_parts TEXT[];
    v_mod_id TEXT;
    v_act TEXT;
    v_eff TEXT;
BEGIN
    -- A) super_admin uses is_system_root = TRUE; also seed all catalog keys for UI completeness
    SELECT id INTO v_role FROM public.app_roles WHERE LOWER(name) = 'super_admin' LIMIT 1;
    IF v_role.id IS NOT NULL THEN
        INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
        SELECT v_role.id, c.permission_key, 'allow', 'ALL_INSTITUTES', d.is_draft
        FROM public.rbac_permission_catalog c
        CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
        ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;
    END IF;

    -- B) admin / director / principal / campus_administrator / department_head get INSTITUTE/DEPARTMENT scope for ADMIN & SHARED modules
    FOR v_role IN
        SELECT id, LOWER(name) AS rname FROM public.app_roles
        WHERE LOWER(name) IN ('admin', 'director', 'principal', 'campus_administrator', 'department_head')
    LOOP
        v_scope := CASE WHEN v_role.rname = 'department_head' THEN 'DEPARTMENT' ELSE 'INSTITUTE' END;
        INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
        SELECT v_role.id, c.permission_key, 'allow', v_scope, d.is_draft
        FROM public.rbac_permission_catalog c
        CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
        WHERE c.portal IN ('ADMIN', 'SHARED')
          AND c.module_id NOT IN ('platform', 'infra_monitor', 'vault_secrets')
          AND (
              v_role.rname = 'admin'
              OR c.module_id NOT IN ('schools_tenants', 'system_config', 'modules_mgmt', 'sms_gateway', 'ai_insights')
          )
          AND (
              c.permission_key NOT IN (
                  'schools_tenants.feature.onboard_school',
                  'schools_tenants.feature.approve_suspend',
                  'schools_tenants.feature.manage_plans',
                  'modules_mgmt.feature.toggle_global',
                  'modules_mgmt.feature.approve_requests'
              )
          )
        ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;
    END LOOP;

    -- C) Domain Staff Roles get their exact domain modules + Executive Basics
    FOR v_role IN SELECT id, LOWER(name) AS rname FROM public.app_roles LOOP
        IF v_role.rname IN ('hr', 'finance', 'hostel', 'library', 'transport', 'exam_ctrl', 'security', 'support', 'staff', 'sports', 'device_administrator', 'facility_manager', 'it_iot_admin', 'iot_operator', 'maintenance_staff', 'auditor', 'view_only') THEN
            -- Executive basics: dashboard, calendar, chat_messaging, ai_chat, documents, alerts_notifications, emergency_sos, my_profile, work_management
            INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
            SELECT v_role.id, c.permission_key,
                   CASE WHEN v_role.rname IN ('auditor', 'view_only') AND c.resource_type = 'CRUD' AND c.action IN ('create','update','delete') THEN 'deny' ELSE 'allow' END,
                   'INSTITUTE', d.is_draft
            FROM public.rbac_permission_catalog c
            CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
            WHERE c.module_id IN ('dashboard', 'calendar', 'chat_messaging', 'ai_chat', 'documents', 'alerts_notifications', 'emergency_sos', 'my_profile', 'work_management', 'leaderboard_xp')
              AND c.permission_key NOT IN ('work_management.feature.override_retrospective', 'calendar.feature.override_any_event', 'documents.feature.permanent_delete', 'leaderboard_xp.feature.reverse_xp', 'leaderboard_xp.feature.manage_rules')
            ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;
        END IF;

        -- Domain-specific module grants
        INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
        SELECT v_role.id, c.permission_key,
               CASE WHEN v_role.rname IN ('auditor', 'view_only') AND c.resource_type = 'CRUD' AND c.action IN ('create','update','delete') THEN 'deny' ELSE 'allow' END,
               CASE WHEN v_role.rname = 'driver' THEN 'ASSIGNED' ELSE 'INSTITUTE' END,
               d.is_draft
        FROM public.rbac_permission_catalog c
        CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
        WHERE (
            (v_role.rname = 'hr' AND c.module_id IN ('hr_suite', 'staff_payroll', 'users'))
            OR (v_role.rname = 'finance' AND c.module_id IN ('fee_management', 'staff_payroll', 'inventory'))
            OR (v_role.rname = 'hostel' AND c.module_id IN ('hostel_mgmt', 'visitors'))
            OR (v_role.rname = 'library' AND c.module_id IN ('library_catalog'))
            OR (v_role.rname = 'transport' AND c.module_id IN ('bus_tracking'))
            OR (v_role.rname = 'driver' AND c.portal = 'DRIVER')
            OR (v_role.rname = 'exam_ctrl' AND c.module_id IN ('exam_system', 'results_assessment', 'classes'))
            OR (v_role.rname IN ('support', 'staff') AND c.module_id IN ('live_chat', 'contact_management', 'it_support'))
            OR (v_role.rname = 'security' AND c.module_id IN ('visitors', 'biometric_gate', 'emergency_sos'))
            OR (v_role.rname IN ('device_administrator', 'facility_manager', 'it_iot_admin', 'iot_operator', 'maintenance_staff') AND c.module_id IN ('campus'))
            OR (v_role.rname IN ('auditor', 'view_only') AND c.module_id IN ('audit_logs', 'dashboard'))
        )
        ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;

        -- Academic roles (teacher, student, parent)
        IF v_role.rname = 'teacher' THEN
            INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
            SELECT v_role.id, c.permission_key, 'allow', 'CLASS_SECTION', d.is_draft
            FROM public.rbac_permission_catalog c
            CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
            WHERE (c.portal = 'ACADEMIC' AND c.module_id = 'academic_teacher_portal')
               OR c.portal = 'SHARED'
            ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;
        ELSIF v_role.rname IN ('student', 'parent') THEN
            INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
            SELECT v_role.id, c.permission_key, 'allow', 'SELF', d.is_draft
            FROM public.rbac_permission_catalog c
            CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
            WHERE (c.portal = 'ACADEMIC' AND c.module_id = 'academic_student_portal')
               OR (c.portal = 'SHARED' AND c.feature_key IS NULL)
            ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;
        END IF;
    END LOOP;

    -- D) Honor any explicit legacy colon overrides ("module_id:action:allow|deny") saved in app_roles.permissions
    FOR v_role IN SELECT id, permissions FROM public.app_roles WHERE permissions IS NOT NULL LOOP
        FOREACH v_perm IN ARRAY v_role.permissions LOOP
            IF v_perm LIKE '%:%:%' THEN
                v_parts := string_to_array(v_perm, ':');
                v_mod_id := v_parts[1];
                v_act := v_parts[2];
                v_eff := LOWER(COALESCE(v_parts[3], 'allow'));
                IF v_eff IN ('allow', 'deny') THEN
                    INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
                    SELECT v_role.id, c.permission_key, v_eff, 'INSTITUTE', false
                    FROM public.rbac_permission_catalog c
                    WHERE c.module_id = v_mod_id
                      AND (
                          (v_act IN ('create','read','update','delete') AND c.resource_type = 'CRUD' AND c.action = v_act)
                          OR (v_act = 'read' AND c.resource_type IN ('MODULE','SCREEN'))
                          OR (v_act = 'export' AND c.feature_key LIKE 'export%')
                          OR (v_act = 'approve' AND c.feature_key LIKE 'approve%')
                      )
                    ON CONFLICT (role_id, permission_key, is_draft) DO UPDATE SET effect = EXCLUDED.effect;
                END IF;
            END IF;
        END LOOP;
    END LOOP;
END $$;

COMMIT;
