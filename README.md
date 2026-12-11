# EduSHAMIIT — Enterprise Smart Campus & EdTech Ecosystem

**EduSHAMIIT** is a full-stack, self-hosted Smart Campus, Learning Management, and Institutional ERP platform. It unifies **5 Flutter applications**, a **high-concurrency FastAPI backend**, **AI/RAG & Voice agents**, **LiveKit WebRTC video & recording**, **IoT/MQTT hardware control (ESP32)**, **automated UPI payment reconciliation**, an **enterprise multi-SIM SMS gateway**, and a **self-hosted Supabase + PostgreSQL (`pgvector`)** data layer—all deployable with a single command.

---

## System Architecture

```mermaid
flowchart TB
    subgraph Clients["Client Applications (Flutter / Dart)"]
        AC["edu_shamiit_academic<br/>(Students & Teachers)"]
        AD["edu_shamiit_admin<br/>(Admin Suite & Core Controller)"]
        CORE["edu_shamiit_core<br/>(Shared Models, Services, UI)"]
        PB["edu_shamiit_payment_bridge<br/>(Android UPI Listener)"]
        SMS["shamiit_sms_gateway<br/>(Multi-SIM SMS Terminal)"]
    end

    subgraph Edge["Edge & Load Balancing"]
        NGINX["Nginx (:80)<br/>Reverse Proxy & LB"]
        KONG["Supabase Kong (:8000)<br/>API Gateway"]
    end

    subgraph Compute["Backend & Real-Time Services"]
        API["FastAPI Backend<br/>(60+ Routers, AI, WS)"]
        LK["LiveKit + Egress<br/>(WebRTC Live Classes & Recording)"]
        MQTT["Mosquitto (:1883 / :9001)<br/>IoT / ESP32 Broker"]
        REDIS["Redis (:6379)<br/>Cache & Sessions"]
    end

    subgraph Data["Data & Self-Hosted Supabase Stack"]
        DB["PostgreSQL 15 + pgvector (:5432)<br/>681 SQL Migrations"]
        AUTH["GoTrue (Auth / JWT / OTP)"]
        REST["PostgREST (Auto REST)"]
        RT["Realtime (WebSockets)"]
        STOR["Storage + imgproxy (:5000)"]
        STUDIO["Supabase Studio (:54323)"]
    end

    AC & AD & PB & SMS --> NGINX
    AC & AD --> KONG
    NGINX --> API
    API --> DB
    API --> REDIS
    API --> MQTT
    API --> LK
    KONG --> AUTH & REST & RT & STOR
    AUTH & REST & RT & STOR --> DB
    STUDIO --> DB
```

---

## Core Modules & Applications

### 1. Client Applications (Flutter)
| Package | Purpose | Key Responsibilities |
|---|---|---|
| [`edu_shamiit_academic`](file:///d:/EduSHAMIIT/edu_shamiit_academic) | **Unified Student & Teacher App** | Live classes, LMS courses, exams & results, attendance, AI tutor/chat, whiteboards, notices, and campus services. |
| [`edu_shamiit_admin`](file:///d:/EduSHAMIIT/edu_shamiit_admin) | **Admin Suite & Core Controller** | Institutional ERP: bulk onboarding, HR & recruitment, finance/payments, hostel, transport, library, inventory, GIS/campus, and system config. |
| [`edu_shamiit_core`](file:///d:/EduSHAMIIT/edu_shamiit_core) | **Shared Core Library** | Common Dart models, API/Supabase services, constants, themes, and reusable UI widgets shared across apps. |
| [`edu_shamiit_payment_bridge`](file:///d:/EduSHAMIIT/edu_shamiit_payment_bridge) | **Android UPI Payment Bridge** | Listens to Android UPI payment notifications and reconciles transactions automatically with the backend. |
| [`shamiit_sms_gateway`](file:///d:/EduSHAMIIT/shamiit_sms_gateway) | **Enterprise Multi-SIM SMS Gateway** | Android-based multi-SIM SMS terminal for automated OTPs, alerts, and institutional broadcasts. |

---

## Application-Wise Screens & Features

### 1. `edu_shamiit_academic` (Unified Student & Teacher App)
Built on top of `edu_shamiit_core`, providing role-aware academic workflows:
- **Shared Screens:** Splash, Login, AI Chat (`ai_chat_screen.dart`), Documents (`documents_screen.dart`), Leave Management (`leave_screen.dart`), Messaging (`messaging_screen.dart`), Voice/Video Calls (`call_screen.dart`), and In-App Live Class Rooms (`in_app_live_room_screen.dart`).
- **Student Exam Suite:** Online Exams (`online_exam_screen.dart`), Exam Details & Instructions, Identity Verification (`identity_verification_screen.dart`), Live Exam Taking (`live_exam_taking_screen.dart`), Exam Submission, and Exam Results (`exam_result_screen.dart`).
- **Student Campus & Gamification:** Student Achievements & XP (`student_achievements_screen.dart`), Student Transport Tracking (`student_transport_screen.dart`).

### 2. `edu_shamiit_admin` (Admin Suite & Core Controller)
Enterprise institutional ERP and multi-role operations console:
- **Core & Role Dashboards:** Login, Main Dashboard (`dashboard_screen.dart`), Super Admin Dashboard (`super_admin_dashboard_screen.dart`), Driver Dashboard & Driver Timetable (`driver_dashboard_screen.dart`, `driver_timetable_screen.dart`).
- **Admin Tabs:** Finance (`finance_tab.dart`), Support (`support_tab.dart`).
- **Admin Modules (`screens/modules/`):**
  - `institutes` — Institution & campus management
  - `users` & `roles` — User directory, RBAC, and permissions
  - `recruit` — Recruitment & HR onboarding
  - `fleet` — Transport & vehicle fleet operations
  - `infra` — Infrastructure, space booking, and maintenance
  - `tickets` — Helpdesk & support ticket resolution
  - `config` — System-wide configuration & lookups
  - `quick_access` — Role-based quick-action shortcuts

### 3. `edu_shamiit_core` (Shared Core Library)
Reusable feature screens, providers, models, and widgets shared by Academic and Admin apps:
- **26 Feature Screen Modules (`lib/screens/`):**
  - `ai_chat`, `alerts`, `attendance`, `auth`, `calendar`, `call`, `campus`
  - `classes`, `contact_management`, `documents`, `exams`, `hostel`, `inventory`
  - `leaderboard_xp`, `library`, `live_chat`, `live_classes`, `lms`, `lookups`
  - `messaging`, `notices`, `payment_management`, `profile`, `results_assessment`, `visitors`, `work_management`
- **Shared Services & Widgets:** Biometric auth, WebRTC call service, push/in-app notification overlays, UPI QR code view, bulk data transfer dialogs, and permission gates.

### 4. `edu_shamiit_payment_bridge` (Android UPI Payment Listener)
Automated fee & payment reconciliation app for Android:
- **Auth & Onboarding:** Splash, Login, Forgot Password, OTP Verification, Reset Password, Privacy Policy.
- **Core Operations:** Main Navigation Shell, Dashboard (`dashboard_screen.dart`), Live Notifications (`notifications_screen.dart`), Transactions (`transactions_screen.dart`), Transaction Details (`transaction_details_screen.dart`).
- **Analytics & Archives:** Insights (`insights_screen.dart` with matched payments chart), Archived Alerts (`archived_alerts_screen.dart`), Archived Transactions (`archived_transactions_screen.dart`).
- **Diagnostics & Config:** Settings (`settings_screen.dart`), Diagnostics (`diagnostics_screen.dart`), Dynamic Parser Studio & PhonePe filter dialogs.

### 5. `shamiit_sms_gateway` (Enterprise Multi-SIM SMS Gateway)
Android multi-SIM SMS automation terminal:
- **Auth & Onboarding:** Splash, Login, Forgot Password, OTP Verification, Reset Password, Privacy Policy.
- **SMS Operations:** Main Navigation Shell, Dashboard (`dashboard_screen.dart`), Send SMS (`send_sms_screen.dart`), Message Templates (`message_templates_screen.dart`), Automation Rules (`automation_rules_screen.dart`).
- **Monitoring & Logs:** Live Monitoring (`monitoring_screen.dart`), Logs (`logs_screen.dart`), Message Details (`message_details_screen.dart`).
- **Hardware & Config:** SIM Configuration (`sim_config_screen.dart`), Device Info (`device_info_screen.dart`), Diagnostics (`diagnostics_screen.dart`), Settings (`settings_screen.dart`).

---

### 2. Backend (`EduSHAMIIT Backend/backend`)
A modular **FastAPI** application (`app/`) with **60+ API routers** (`app/api/`), **AI agents** (`app/agents/`), and **background/real-time services** (`app/services/`):

- **Academics & LMS:** `classes`, `lms`, `live_classes`, `live_class_ssot_sql`, `exams`, `exam_review`, `results_assessment`, `whiteboards`, `collab_editor`, `leaderboard_xp`, `attendance`
- **Administration & ERP:** `students_admin`, `teachers_admin`, `bulk_onboarding`, `departments`, `hr_overview`, `hr_documents`, `hr_training`, `recruitment`, `hostel`, `transport`, `library`, `inventory`, `maintenance`, `visitors`, `space_booking`, `work_management`
- **Finance & Messaging:** `payments`, `payments_management`, `payment_bridge`, `sms_gateway`, `broadcasts`, `announcements`, `notices`, `tickets`, `contact`, `message_queue`
- **AI, Voice & Real-Time:**
  - **RAG & LangChain:** `rag_service.py`, `langchain_agent.py`, `ai_assistant_service.py`
  - **Vision & Camera Attendance:** `vision_service.py`, `camera_attendance.py`, `image_studio_service.py`
  - **Voice & Speech:** `whisper_service.py`, `tts_service.py`, `voice.py`, `calls.py`
  - **Live WebSockets:** `live_chat_ws.py`, `whiteboard_ws.py`, `exam_monitoring_ws.py`, `transport_ws.py`
- **IoT & Hardware (`EduSHAMIIT Backend/esp32`):** `iot.py`, `device_management.py`, `mqtt_service.py`, `iot_controller.py`, and ESP32 relay controller firmware.

---

### 3. Database & Self-Hosted Supabase (`EduSHAMIIT Database`)
- **681 SQL migrations** in [`EduSHAMIIT Database/edushamiit-db/migrations`](file:///d:/EduSHAMIIT/EduSHAMIIT%20Database/edushamiit-db/migrations) (auto-executed on first boot in alphabetical order).
- Powered by `supabase/postgres:15.8.1` with **`pgvector`** for AI embeddings and semantic search.
- Full self-hosted Supabase suite: **GoTrue** (Auth/JWT/OTP), **PostgREST** (Auto REST), **Realtime** (WebSockets), **Storage + imgproxy**, **postgres-meta**, and **Supabase Studio**.

---

## Quick Start

### 1. Docker Stack (Backend, Database, Supabase, LiveKit, MQTT, Nginx)
```bash
# 1. Copy environment template and configure secrets
cp .env.example .env

# 2. Build and launch the entire stack
docker compose up -d --build
```
All **681 database migrations** run automatically on first boot.

### 2. Running Flutter Apps (Windows)
- **Academic App:** `run_academic.bat`
- **Admin App:** `run_admin.bat`

---

## Services & Ports

| Service | Image / Source | Port(s) | Purpose |
|---|---|---|---|
| `nginx` | `nginx:alpine` | **80** | Reverse proxy & load balancer for FastAPI |
| `api` | `EduSHAMIIT Backend/backend` | — | FastAPI application server |
| `kong` | `kong/kong:3.9.1` | **8000** | Supabase API Gateway (REST/Auth/Storage/Realtime) |
| `studio` | `supabase/studio:2026.04.08` | **54323** | Supabase Studio Dashboard UI |
| `db` | `supabase/postgres:15.8.1` | **5432** | PostgreSQL + `pgvector` + Supabase schemas |
| `storage` | `supabase/storage-api:1.48.26` | **5000** | File / object storage & S3 Gateway |
| `redis` | `redis:7-alpine` | **6379** | Caching & session store |
| `mosquitto` | `eclipse-mosquitto:2` | **1883 / 9001** | MQTT broker for IoT / ESP32 (TCP & WebSockets) |
| `livekit` / `egress` | `livekit/` | — | WebRTC live classes & recording egress |
| `auth`, `rest`, `realtime`, `imgproxy`, `meta` | Supabase stack | Internal | Auth, Auto-REST, WebSockets, Image transforms, DB meta |

---

## Access URLs

| Interface | URL | Credentials |
|---|---|---|
| **FastAPI Docs (Swagger)** | http://localhost/docs | — |
| **FastAPI Health** | http://localhost/health | — |
| **Supabase Kong Gateway** | http://localhost:8000 | — |
| **Supabase Studio** | http://localhost:54323 | `DASHBOARD_USERNAME` / `DASHBOARD_PASSWORD` from `.env` |

---

## Common Commands (`Makefile` & Docker)

You can use `make help` to view all shortcuts, or run them directly:

```bash
make up           # Build & start everything
make start        # Start without rebuilding
make down         # Stop all services (keep volumes)
make reset        # Wipe all data volumes and restart fresh
make logs         # Tail logs for all services
make logs-api     # Tail logs for a specific service
make ps           # Show container status and health
make shell-db     # Open psql shell inside Postgres
make db-tables    # Count tables in public schema
make shell-redis  # Open redis-cli inside Redis
```

---

## Repository Structure

```text
EduSHAMIIT/
├── docker-compose.yml              # Unified container stack definition
├── Makefile                        # Developer & ops shortcuts
├── .env.example                    # Environment variable template
├── cloudbuild.yaml                 # CI/CD build configuration
├── run_academic.bat                # Windows launcher for Academic app
├── run_admin.bat                   # Windows launcher for Admin app
├── run_migrations.py               # Migration runner utility
├── seed_ncert_courses.py           # NCERT course seeding script
│
├── EduSHAMIIT Backend/
│   ├── backend/app/                # FastAPI app (api/, agents/, services/, middleware/, utils/)
│   ├── esp32/relay_controller/     # ESP32 IoT firmware
│   ├── scripts/                    # Operational scripts (e.g. face enrollment, verification)
│   └── tests/                      # Backend integration & edge-case tests
│
├── EduSHAMIIT Database/
│   └── edushamiit-db/migrations/   # 681 idempotent SQL migration files
│
├── edu_shamiit_academic/           # Flutter Student & Teacher app
├── edu_shamiit_admin/              # Flutter Admin Suite & Core Controller
├── edu_shamiit_core/               # Shared Flutter library
├── edu_shamiit_payment_bridge/     # Android UPI notification listener
├── shamiit_sms_gateway/            # Android multi-SIM SMS gateway
│
├── infrastructure/                 # Infrastructure configs
├── livekit/                        # LiveKit & Egress configuration
├── mosquitto/                      # MQTT broker config
├── nginx/                          # Nginx load balancer config
├── network-setup/                  # Network setup scripts
└── volumes/                        # Supabase init SQL, Kong, and Vector configs
```

---

## Production Checklist

- [ ] Replace all placeholder secrets in `.env`
- [ ] Generate new `ANON_KEY` and `SERVICE_ROLE_KEY` JWTs signed with your `JWT_SECRET`
- [ ] Set `ENABLE_EMAIL_AUTOCONFIRM=false` for production
- [ ] Set `DEBUG=false` and `ENVIRONMENT=production`
- [ ] Configure real SMTP credentials
- [ ] Set `allow_anonymous false` in `mosquitto/mosquitto.conf` and add a password file
- [ ] Put Nginx behind a TLS-terminating reverse proxy (Caddy/Traefik) for HTTPS
