# Deployment Architecture & Operational Runbook

## 1. Containerized Runtime Topology (`docker-compose.yml`)

| Service / Container | Role | Port Mapping |
| --- | --- | --- |
| `supabase-db` | PostgreSQL 15 database (`postgres`) + RLS + SPs | `5432`, `54322 -> 5432` |
| `supabase-kong` | Supabase API Gateway (Auth, REST, Storage) | `8000 -> 8000`, `8440 -> 8443` |
| `supabase-auth` | GoTrue authentication engine (`auth.users`) | Internal `:9999` |
| `edushamiit-redis` | Redis session / RBAC / payload cache | `6379 -> 6379` |
| `edushamiit-api` | FastAPI backend (`/app/app` bind-mounted) | Internal `:8000` |
| `edushamiit-nginx` | Reverse proxy gateway routing `/auth/v1/`, `/rest/v1/`, `/storage/v1/`, `/api/*` | `8082 -> 80`, `8442 -> 443` |

## 2. Database Migration Execution Order

1. Keep only forward versioned `.sql` scripts inside `EduSHAMIIT Database/edushamiit-db/migrations/`. Keep rollback scripts under `EduSHAMIIT Database/edushamiit-db/rollbacks/`.
2. Run forward migrations safely (idempotent tracking via `public.schema_migrations`):
   ```bash
   python d:\EduSHAMIIT\run_migrations.py
   ```
3. Current verified state: **696 / 696** migrations applied (including SaaS control-plane migrations `658` through `672`).

## 3. Environment Variables & Secrets Hygiene

- Configure `.env` from `.env.example` without committing secrets (`DATABASE_URL`, `SUPABASE_JWT_SECRET`, `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `RAZORPAY_WEBHOOK_SECRET` / `RAZORPAY_SECRET`, SMTP settings).
- Platform global secrets edited in `platform_settings` (`secret_masked_fields`) strip raw credential strings before persistence and retain only boolean status flags (`has_<field>`), never returning plaintext secrets to browser clients.

## 4. Health & Verification Checks

- Backend container health: `http://127.0.0.1:8000/health` inside `edushamiit-api` -> `{"status":"healthy","service":"EduSHAMIIT API","ai":"Shami"}`.
- Gateway proxy check (bypassing any OS `HTTP_PROXY` for loopback): `curl --noproxy "*" http://127.0.0.1:8082/health` -> HTTP `200`.
- OpenAPI route verification: `/api/platform/*` and `/api/v1/platform/*` expose all 134 path-method entries.
