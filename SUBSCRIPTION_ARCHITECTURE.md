# SaaS Subscription, Entitlement & Billing Architecture

## 1. Schema & Normalized Entities (`661_saas_subscriptions_billing_and_features_schema.sql`)

- **`subscription_plans`**: Stores commercial plan tiers (`code`, `plan_type`, monthly/yearly pricing, `discount_percent`, `offer_text`, `trial_days`, `grace_period_days`, default quotas `max_students`, `max_teachers`, `max_users`, `max_storage_mb`, active toggle).
- **`subscription_features`**: Seeded 14 feature & quota keys:
  - Feature flags: `feature.ai_chat`, `feature.custom_reports`, `feature.fleet_gps`, `feature.hostel`, `feature.hr_payroll`, `feature.iot_campus`, `feature.live_classes`, `feature.lms`, `feature.payment_bridge`, `feature.sms_gateway`
  - Quotas: `limit.max_students`, `limit.max_teachers`, `limit.max_users`, `limit.max_storage_mb`
- **`subscription_plan_features` & `institute_feature_overrides`**: Per-plan defaults plus time-bounded institute-level feature/quota overrides.
- **`institute_subscriptions`**: Tracks `status` (`trial`, `active`, `grace_period`, `expired`, `suspended`, `cancelled`), `billing_cycle` (`trial`, `monthly`, `yearly`, `custom`), trial window, period dates, and grace period.
- **`subscription_invoices`, `subscription_payments`, `subscription_events`**: Invoicing (`TAX`, discount, totals), payment history with `UNIQUE(idempotency_key)`, and lifecycle audit events.

## 2. Backend Entitlement & Quota Enforcement

- **`fn_platform_check_institute_entitlement(institute_id, feature_key)`** (`671`):
  - Resolves current status (`trial` -> `grace_period` -> `expired`; `active` -> `grace_period` -> `expired`).
  - Counts live students, teachers, total users (excluding `platform_users`), and storage usage (`institute_storage_usage`).
  - Resolves limits via priority order: `institute_feature_overrides` > `subscription_plan_features` > `subscription_plans.(max_students/max_teachers/max_users/max_storage_mb)` > `subscription_features.default_limit`.
- **FastAPI Service (`app/services/subscription_service.py`)**:
  - `ensure_institute_subscription_active`, `ensure_feature_enabled`, `ensure_quota_available`, `require_subscription_feature`.
- **Request Middleware & Registration Guards**:
  - `enforce_modules_middleware` (`app/main.py`) blocks suspended/expired institutes and disabled subscription modules (such as `feature.lms`) with HTTP `403`.
  - `/api/auth/register` (`app/api/auth.py`) enforces active subscription plus `limit.max_users`, `limit.max_students`, and `limit.max_teachers` before creating users.

## 3. Verified & Idempotent Webhook Billing

- Endpoint: `POST /api/platform/billing/webhooks/razorpay` (`app/platform/subscriptions.py`)
- Computes expected HMAC-SHA256 hex digest using configured Razorpay webhook secret and compares with `X-Razorpay-Signature` via `hmac.compare_digest`. Rejects invalid/missing signatures with HTTP `401` and logs `PAYMENT_WEBHOOK_INVALID_SIGNATURE`.
- Calls `fn_platform_record_payment_idempotent(...)` keyed by `idempotency_key` (`razorpay:{payment_id}`). Captured verified payments automatically mark the invoice `paid` and extend/renew `institute_subscriptions`; duplicate webhook deliveries return `duplicate: true` without creating duplicate payment ledger rows.
