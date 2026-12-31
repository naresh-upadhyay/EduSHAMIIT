"""
Supabase Client - Uses direct HTTP requests to Supabase REST API.
This bypasses the supabase Python client library which has compatibility issues.
"""
import httpx
import json
import os
from app.config import settings

_client = None


class SupabaseClient:
    """Direct HTTP client for Supabase REST API."""

    def __init__(self, url: str, key: str):
        if "localhost" in url:
            url = url.replace("localhost", "127.0.0.1")
        self.url = url.rstrip("/")
        
        # Clean/sanitize key
        if key:
            key = key.strip().strip("'\"")
        self.key = key or ""
        
        self.headers = {
            "Content-Type": "application/json",
            "Prefer": "return=representation"
        }
        
        if self.key and self.key not in ("your-supabase-service-role-key", "your-supabase-anon-key"):
            self.headers["apikey"] = self.key
            self.headers["Authorization"] = f"Bearer {self.key}"
            
        self.auth_url = f"{self.url}/auth/v1"
        self.rest_url = f"{self.url}/rest/v1"
        self._async_client = None

    async def get_async_client(self):
        """Get or create the async httpx client with connection pooling."""
        import asyncio
        current_loop = asyncio.get_running_loop()
        if (
            self._async_client is None
            or self._async_client.is_closed
            or getattr(self, "_async_client_loop", None) != current_loop
        ):
            limits = httpx.Limits(max_keepalive_connections=20, max_connections=50)
            self._async_client = httpx.AsyncClient(timeout=10.0, limits=limits)
            self._async_client_loop = current_loop
        return self._async_client

    async def close(self):
        """Close the async client."""
        if self._async_client and not self._async_client.is_closed:
            await self._async_client.aclose()

    def table(self, table_name: str):
        """Get a table query builder."""
        return TableQuery(self, table_name)

    def rpc(self, function_name: str, params: dict = None):
        """Call a Postgres RPC function."""
        q = TableQuery(self, "_rpc")
        q._operation = "rpc"
        q._function_name = function_name
        q._data = params or {}
        return q

    def auth(self):
        """Get auth client."""
        return AuthClient(self)


class AuthClient:
    """Supabase Auth client using direct HTTP."""

    def __init__(self, client: SupabaseClient):
        self.client = client

    def _get_error_message(self, error_data: dict, default: str) -> str:
        """Extract a readable error message from Supabase auth response."""
        # Handle specific error codes for better user experience
        if isinstance(error_data, dict):
            error_code = error_data.get("error_code") or error_data.get("error")
            if error_code == "user_already_exists" or "already registered" in str(error_data).lower():
                return "Email already exists"
                
            return (
                error_data.get("msg") or 
                error_data.get("message") or 
                error_data.get("error_description") or 
                error_data.get("error") or 
                default
            )
        return str(error_data) if error_data else default

    def _check_key(self):
        """Ensure the Supabase service role key is correctly configured."""
        if not self.client.key or self.client.key in ("your-supabase-service-role-key", "your-supabase-anon-key", ""):
            raise Exception("Supabase Service Role Key (SUPABASE_SERVICE_ROLE_KEY) is missing or not configured in environment or GitHub Secrets. Please add it to your GitHub Repository Secrets.")

    async def sign_in_with_password(self, credentials: dict) -> dict:
        """Sign in with email and password."""
        self._check_key()
        email = credentials.get("email")
        password = credentials.get("password")
        client = await self.client.get_async_client()

        headers = {
            "Content-Type": "application/json"
        }
        if self.client.key:
            headers["apikey"] = self.client.key

        response = await client.post(
            f"{self.client.auth_url}/token?grant_type=password",
            headers=headers,
            json={"email": email, "password": password},
            timeout=10.0
        )

        if response.status_code != 200:
            error = response.json()
            raise Exception(self._get_error_message(error, "Login failed"))

        data = response.json()
        return AuthResponse(data)

    async def sign_up(self, credentials: dict) -> dict:
        """Sign up with email and password."""
        self._check_key()
        email = credentials.get("email")
        password = credentials.get("password")
        client = await self.client.get_async_client()

        response = await client.post(
            f"{self.client.auth_url}/signup",
            headers=self.client.headers,
            json={"email": email, "password": password},
            timeout=10.0
        )

        if response.status_code != 200:
            error = response.json()
            raise Exception(self._get_error_message(error, "Registration failed"))

        data = response.json()
        return AuthResponse(data)

    async def refresh_session(self, refresh_token: str) -> dict:
        """Refresh the session using a refresh token."""
        self._check_key()
        client = await self.client.get_async_client()
        response = await client.post(
            f"{self.client.auth_url}/token?grant_type=refresh_token",
            headers=self.client.headers,
            json={"refresh_token": refresh_token},
            timeout=10.0
        )

        if response.status_code != 200:
            error = response.json()
            raise Exception(self._get_error_message(error, "Token refresh failed"))

        data = response.json()
        return AuthResponse(data)

    async def admin_create_user(self, user_data: dict) -> dict:
        """Create a user using admin privileges (service role key) with auto-confirm."""
        self._check_key()
        client = await self.client.get_async_client()

        payload = {
            "email": user_data.get("email"),
            "password": user_data.get("password"),
            "email_confirm": True
        }
        if "user_metadata" in user_data:
            payload["user_metadata"] = user_data["user_metadata"]
        if "app_metadata" in user_data:
            payload["app_metadata"] = user_data["app_metadata"]

        response = await client.post(
            f"{self.client.auth_url}/admin/users",
            headers=self.client.headers,
            json=payload,
            timeout=10.0
        )

        if response.status_code not in (200, 201):
            try:
                error = response.json()
            except Exception:
                error = {"msg": response.text}
            raise Exception(self._get_error_message(error, "User creation failed"))

        data = response.json()
        return AuthResponse(data)

    async def admin_delete_user(self, user_id: str):
        """Delete a user using admin privileges (service role key)."""
        self._check_key()
        client = await self.client.get_async_client()
        response = await client.delete(
            f"{self.client.auth_url}/admin/users/{user_id}",
            headers=self.client.headers,
            timeout=10.0
        )

        if response.status_code not in (200, 204):
            # Try to get error message from JSON response
            try:
                error = response.json()
            except Exception:
                error = {"msg": response.text}
            raise Exception(self._get_error_message(error, "User deletion failed"))

        return True

    async def admin_update_user(self, user_id: str, attributes: dict):
        """Update a user using admin privileges (service role key)."""
        self._check_key()
        client = await self.client.get_async_client()
        response = await client.put(
            f"{self.client.auth_url}/admin/users/{user_id}",
            headers=self.client.headers,
            json=attributes,
            timeout=10.0
        )

        if response.status_code not in (200, 204):
            try:
                error = response.json()
            except Exception:
                error = {"msg": response.text}
            raise Exception(self._get_error_message(error, "User update failed"))

        return True

    async def admin_get_user_by_email(self, email: str):
        """Find an auth user by email via paginated admin users endpoint."""
        self._check_key()
        client = await self.client.get_async_client()
        target = (email or "").strip().lower()
        if not target:
            return None
        try:
            for page in range(1, 11):
                response = await client.get(
                    f"{self.client.auth_url}/admin/users",
                    headers=self.client.headers,
                    params={"page": page, "per_page": 200},
                    timeout=10.0,
                )
                if response.status_code != 200:
                    break
                data = response.json()
                users = data.get("users", []) if isinstance(data, dict) else (data if isinstance(data, list) else [])
                for u in users:
                    if str(u.get("email") or "").strip().lower() == target:
                        return u
                if len(users) < 200:
                    break
        except Exception:
            pass
        return None


class AuthResponse:
    """Auth response wrapper."""

    def __init__(self, data: dict):
        self.data = data or {}
        # Handle cases where user data is nested or root level (e.g. email confirmation required)
        if "user" in self.data:
            self.user = User(self.data.get("user", {}))
        elif "id" in self.data:
            self.user = User(self.data)
        else:
            self.user = User({})
            
        # Session data is at the top level of the response
        self.session = Session(self.data)


class User:
    """User object."""

    def __init__(self, data: dict):
        self.id = data.get("id")
        self.email = data.get("email")
        self.data = data


class Session:
    """Session object."""

    def __init__(self, data: dict):
        # The refresh_token and access_token are at the top level
        self.access_token = data.get("access_token")
        self.refresh_token = data.get("refresh_token")
        self.data = data


class TableQuery:
    """Table query builder using direct HTTP."""

    def __init__(self, client: SupabaseClient, table_name: str):
        self.client = client
        self.table_name = table_name
        self._select = "*"
        self._filters = []
        self._order = None
        self._limit = None
        self._offset = None
        self._single = False
        self._maybe_single = False
        self._count = None
        self._operation = "select"
        self._data = None

    def select(self, columns: str):
        """Select columns."""
        self._select = columns
        return self

    def count(self, count_type: str = "exact"):
        """Get the count of records."""
        self._count = count_type
        return self

    def eq(self, column: str, value):
        """Filter by equality."""
        self._filters.append(f"{column}=eq.{value}")
        return self

    def neq(self, column: str, value):
        """Filter by not equal."""
        self._filters.append(f"{column}=neq.{value}")
        return self

    def gt(self, column: str, value):
        """Filter by greater than."""
        self._filters.append(f"{column}=gt.{value}")
        return self

    def gte(self, column: str, value):
        """Filter by greater than or equal."""
        self._filters.append(f"{column}=gte.{value}")
        return self

    def lt(self, column: str, value):
        """Filter by less than."""
        self._filters.append(f"{column}=lt.{value}")
        return self

    def lte(self, column: str, value):
        """Filter by less than or equal."""
        self._filters.append(f"{column}=lte.{value}")
        return self

    def like(self, column: str, pattern: str):
        """Filter by like pattern."""
        self._filters.append(f"{column}=like.{pattern}")
        return self

    def ilike(self, column: str, pattern: str):
        """Filter by case-insensitive like."""
        self._filters.append(f"{column}=ilike.{pattern}")
        return self

    def is_(self, column: str, value: str):
        """Filter by is (null, not.null, true, false)."""
        norm = str(value).strip().lower()
        if norm in ("not.null", "not null"):
            self._filters.append(f"{column}=not.is.null")
        else:
            self._filters.append(f"{column}=is.{norm}")
        return self

    def not_is(self, column: str, value: str):
        """Filter by negated is (e.g. not.is.null)."""
        self._filters.append(f"{column}=not.is.{value}")
        return self

    def in_(self, column: str, values: list):
        """Filter by in list."""
        formatted_values = ",".join([f'"{v}"' if isinstance(v, str) else str(v) for v in values])
        self._filters.append(f"{column}=in.({formatted_values})")
        return self

    def contains(self, column: str, value):
        """Filter by contains (for JSONB)."""
        self._filters.append(f"{column}=cs.{value}")
        return self

    def or_(self, condition: str):
        """Add an OR condition."""
        self._filters.append(f"or=({condition})")
        return self

    def order(self, column: str, ascending: bool = True):
        """Order results. Appends clauses cleanly when chained for PostgREST multi-column ordering."""
        direction = "asc" if ascending else "desc"
        clause = f"{column}.{direction}"
        self._order = f"{self._order},{clause}" if self._order else clause
        return self

    def limit(self, count: int):
        """Limit results."""
        self._limit = count
        return self

    def offset(self, count: int):
        """Offset results."""
        self._offset = count
        return self

    def single(self):
        """Expect single result."""
        self._single = True
        return self

    def maybe_single(self):
        """Expect single result or null."""
        self._maybe_single = True
        return self

    def insert(self, data: dict):
        """Insert a row."""
        self._operation = "insert"
        self._data = data
        return self

    def update(self, data: dict):
        """Update rows."""
        self._operation = "update"
        self._data = data
        return self

    def upsert(self, data: dict, on_conflict: str = None):
        """Upsert a row."""
        self._operation = "upsert"
        self._data = data
        self._on_conflict = on_conflict
        return self

    def delete(self):
        """Delete rows."""
        self._operation = "delete"
        return self

    def rpc(self, function_name: str, params: dict = None):
        """Call a Postgres function."""
        self._operation = "rpc"
        self._function_name = function_name
        self._data = params or {}
        return self

    def _prepare_request(self):
        if self._operation == "rpc":
            url = f"{self.client.url}/rest/v1/rpc/{self._function_name}"
        else:
            url = f"{self.client.rest_url}/{self.table_name}"

        headers = self.client.headers.copy()
        params = []

        if self._operation == "select":
            params.append(("select", self._select))
        
        if self._filters:
            for f in self._filters:
                key, val = f.split("=", 1)
                params.append((key, val))

        if self._order:
            params.append(("order", self._order))
        if self._limit:
            params.append(("limit", self._limit))
        if self._offset:
            params.append(("offset", self._offset))

        if self._single:
            headers["Prefer"] = "return=representation,resolution=merge-duplicates"
            headers["Accept"] = "application/vnd.pgrst.object+json"
        elif self._maybe_single:
            params.append(("limit", 1))

        if self._count:
            prefer = headers.get("Prefer", "")
            if prefer:
                headers["Prefer"] = f"{prefer},count={self._count}"
            else:
                headers["Prefer"] = f"count={self._count}"

        if self._operation in ("insert", "update", "upsert"):
            prefer = headers.get("Prefer", "")
            if prefer:
                if "return=representation" not in prefer:
                    headers["Prefer"] = f"{prefer},return=representation"
            else:
                headers["Prefer"] = "return=representation"
            
            if self._operation == "upsert":
                headers["Prefer"] = "return=representation,resolution=merge-duplicates"
                if hasattr(self, "_on_conflict") and self._on_conflict:
                    params.append(("on_conflict", self._on_conflict))

        return url, headers, params

    def execute(self) -> dict:
        """Execute the operation synchronously."""
        url, headers, params = self._prepare_request()
        
        with httpx.Client(timeout=15.0) as client:
            if self._operation == "insert" or self._operation == "rpc":
                response = client.post(url, headers=headers, json=self._data, params=params)
            elif self._operation == "update":
                response = client.patch(url, headers=headers, json=self._data, params=params)
            elif self._operation == "upsert":
                response = client.post(url, headers=headers, json=self._data, params=params)
            elif self._operation == "delete":
                response = client.delete(url, headers=headers, params=params)
            else:
                response = client.get(url, headers=headers, params=params)

        if response.status_code not in (200, 201, 204, 206):
            raise Exception(f"Operation failed: {response.text}")

        try:
            data = response.json() if (response.status_code != 204 and response.text.strip()) else []
        except Exception:
            data = []
        return QueryResult(data, response.headers, is_single=self._single, is_maybe_single=self._maybe_single)

    async def aexecute(self) -> dict:
        """Execute the operation asynchronously."""
        url, headers, params = self._prepare_request()
        client = await self.client.get_async_client()

        if self._operation == "insert" or self._operation == "rpc":
            response = await client.post(url, headers=headers, json=self._data, params=params)
        elif self._operation == "update":
            response = await client.patch(url, headers=headers, json=self._data, params=params)
        elif self._operation == "upsert":
            response = await client.post(url, headers=headers, json=self._data, params=params)
        elif self._operation == "delete":
            response = await client.delete(url, headers=headers, params=params)
        else:
            response = await client.get(url, headers=headers, params=params)

        if response.status_code not in (200, 201, 204, 206):
            raise Exception(f"Operation failed: {response.text}")

        try:
            data = response.json() if (response.status_code != 204 and response.text.strip()) else []
        except Exception:
            data = []
        return QueryResult(data, response.headers, is_single=self._single, is_maybe_single=self._maybe_single)


def _clean_data_urls(data):
    if not data:
        return data
    try:
        from app.middleware.auth import get_public_supabase_url
    except ImportError:
        return data
    
    if isinstance(data, list):
        for item in data:
            _clean_data_urls(item)
    elif isinstance(data, dict):
        for k, v in data.items():
            if isinstance(v, str) and v.startswith("http") and ("/storage/v1/object/public/" in v or "/storage/v1/" in v):
                data[k] = get_public_supabase_url(v)
            elif isinstance(v, (dict, list)):
                _clean_data_urls(v)
    return data


class QueryResult:
    """Query result wrapper."""

    def __init__(self, data, headers=None, is_single=False, is_maybe_single=False):
        self.headers = headers or {}
        # Extract count if present in headers (Content-Range: 0-9/100)
        self.count = None
        content_range = self.headers.get("Content-Range")
        if content_range and "/" in content_range:
            try:
                self.count = int(content_range.split("/")[-1])
            except ValueError:
                pass

        data = _clean_data_urls(data)

        if is_single:
            self.data = data if data else None
        elif is_maybe_single:
            if isinstance(data, list):
                self.data = data[0] if data else None
            else:
                self.data = data if data else None
        else:
            if isinstance(data, list):
                self.data = data
            else:
                self.data = [data] if data else []


def get_supabase() -> SupabaseClient:
    """Get Supabase client singleton."""
    global _client
    if _client is None:
        _client = SupabaseClient(settings.SUPABASE_URL, settings.SUPABASE_SERVICE_ROLE_KEY)
    return _client


async def award_xp(
    sb,
    institute_id: str,
    student_id: str,
    amount: int,
    source_type: str,
    source_id: str = None,
    description: str = None,
    idempotency_key: str = None,
    rule_code: str = None,
    awarded_by: str = None,
):
    """
    Awards (or deducts if amount is negative) XP points through the centralized XP Engine,
    updating xp_transactions, recipient_xp_wallets, profiles.xp_points, levels, and notifications.
    """
    try:
        from app.services.xp_engine import award_xp_event
        res = await award_xp_event(
            institute_id=institute_id,
            recipient_id=student_id,
            amount=amount,
            source_type=source_type,
            source_id=source_id,
            description=description,
            idempotency_key=idempotency_key,
            rule_code=rule_code,
            awarded_by=awarded_by,
        )
        if not res.get("success") and not res.get("skipped"):
            return False

        if amount and amount > 0:
            await check_and_award_achievements(sb, institute_id, student_id, source_type)

        try:
            from app.cache.redis_client import invalidate_student_achievements
            await invalidate_student_achievements(institute_id, student_id)
        except Exception:
            pass

        return True
    except Exception as e:
        print(f"Error awarding XP: {str(e)}", flush=True)
        return False


async def check_and_award_achievements(sb, institute_id: str, student_id: str, trigger_type: str):
    """
    Checks student statistics and automatically awards achievements if criteria is met.
    """
    try:
        from app.services.badge_rules import evaluate_and_update_student_badges
        await evaluate_and_update_student_badges(sb, institute_id, student_id)
    except Exception as e:
        print(f"Error checking achievements: {str(e)}", flush=True)


import re as _re
import time as _time

_VAULT_SECRET_CACHE: dict = {}
_VAULT_CACHE_TTL_SECONDS = 5.0


def invalidate_vault_secret_cache():
    """Clear in-process Vault secret resolution cache across subsequent AI/service lookups."""
    _VAULT_SECRET_CACHE.clear()


def _candidate_vault_decryption_keys() -> list:
    """Return deduplicated candidate pgp_sym_decrypt passphrases in priority order."""
    candidates = []
    for attr in ("SUPABASE_JWT_SECRET", "JWT_SECRET", "APP_SECRET_KEY"):
        val = (os.environ.get(attr) or getattr(settings, attr, "") or "").strip()
        if val:
            candidates.append(val[:64])
    candidates.extend([
        "edushamiit_platform_vault_key",
        "shamiit-master-jwt-secret-2026",
    ])
    seen = set()
    out = []
    for k in candidates:
        kk = (k or "").strip()
        if kk and kk not in seen:
            seen.add(kk)
            out.append(kk)
    return out


def _normalize_vault_secret_map(entries):
    """Merge sorted (ts, name, val) entries into a canonical normalized secret dict."""
    resolved = {}
    parsed_creds = {}
    for ts, raw_name, raw_val in entries:
        if not raw_name or raw_val is None:
            continue
        name = str(raw_name).strip()
        val_str = str(raw_val).strip().strip("'\"")
        if not val_str:
            continue
        resolved[name] = val_str
        upper = _re.sub(r"[^A-Z0-9]+", "_", name.upper()).strip("_")

        if upper in ("SMTP_PASS", "SMTP_PASSWORD"):
            resolved["SMTP_PASS"] = val_str
            resolved["SMTP_PASSWORD"] = val_str
        elif upper in ("XAI_API_KEY", "GROK_API_KEY", "XAI_KEY", "GROK_KEY", "XAI_GROK_API_KEY", "XAI_GROK_KEY"):
            resolved["XAI_API_KEY"] = val_str
            resolved["GROK_API_KEY"] = val_str
        elif upper in ("GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_GEMINI_API_KEY", "GEMINI_KEY", "GOOGLE_AI_API_KEY", "GOOGLE_AI_KEY"):
            resolved["GEMINI_API_KEY"] = val_str
            resolved["GOOGLE_API_KEY"] = val_str
        elif upper in ("OPENAI_API_KEY", "OPENAI_KEY", "OPENAI_API_SECRET", "OPENAI_SECRET_KEY"):
            resolved["OPENAI_API_KEY"] = val_str
        elif upper in ("GROQ_API_KEY", "GROQ_KEY", "GROQ_CLOUD_API_KEY"):
            resolved["GROQ_API_KEY"] = val_str
        elif upper in ("OPENROUTER_API_KEY", "OPENROUTER_KEY"):
            resolved["OPENROUTER_API_KEY"] = val_str
        elif upper in ("CLOUDFLARE_API_KEY", "CLOUDFLARE_AI_API_KEY", "CLOUDFLARE_AI_TOKEN", "CLOUDFLARE_WORKERS_AI_TOKEN", "CF_AI_API_KEY"):
            resolved["CLOUDFLARE_API_KEY"] = val_str
        elif upper in ("CLOUDFLARE_ACCOUNT_ID", "CF_ACCOUNT_ID"):
            resolved["CLOUDFLARE_ACCOUNT_ID"] = val_str
        elif upper in ("AI_PROVIDER_PRIORITY", "AI_PRIORITY", "DEFAULT_AI_PROVIDER", "AI_PROVIDER"):
            resolved["AI_PROVIDER_PRIORITY"] = val_str
        elif upper in (
            "SMTP_HOST", "SMTP_PORT", "SMTP_USER", "EMAIL_FROM",
            "SMTP_SENDER_NAME", "SMTP_ENCRYPTION",
            "RAZORPAY_KEY_ID", "RAZORPAY_SECRET", "RAZORPAY_WEBHOOK_SECRET",
            "WEBHOOK_SECRET", "OPENAI_API_KEY", "GROQ_API_KEY", "OPENROUTER_API_KEY",
            "GROK_MODEL", "GEMINI_MODEL", "GROQ_MODELS",
            "CLOUDFLARE_API_KEY", "CLOUDFLARE_ACCOUNT_ID", "CLOUDFLARE_MODEL",
            "OPENROUTER_FALLBACK_MODELS", "AI_PROVIDER_PRIORITY",
            "GOOGLE_OAUTH_REDIRECT_URI",
        ):
            resolved[upper] = val_str
        elif upper in ("GOOGLE_CLIENT_ID", "GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID"):
            resolved["GOOGLE_CLIENT_ID"] = val_str
            resolved["GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID"] = val_str
        elif upper in ("GOOGLE_CLIENT_SECRET", "GOTRUE_EXTERNAL_GOOGLE_CLIENT_SECRET", "GOOGLE_OAUTH_CLIENT_SECRET"):
            resolved["GOOGLE_CLIENT_SECRET"] = val_str
            resolved["GOTRUE_EXTERNAL_GOOGLE_CLIENT_SECRET"] = val_str
            resolved["GOOGLE_OAUTH_CLIENT_SECRET"] = val_str
        elif upper == "RAZORPAY_KEY_SECRET":
            resolved["RAZORPAY_SECRET"] = val_str
        elif name in ("JWT Signing Key", "JWT_SIGNING_KEY"):
            resolved["JWT_SECRET"] = val_str
        elif name in ("DB Connection String", "DB_CONNECTION_STRING"):
            resolved["DATABASE_URL"] = val_str
        elif name in ("SMTP Credential", "SMTP_CREDENTIAL", "SMTP_CREDENTIALS"):
            try:
                user_pass, host_port = (val_str.split("@", 1) + [None])[:2] if "@" in val_str else (val_str, None)
                if ":" in user_pass:
                    u, p = user_pass.split(":", 1)
                    parsed_creds["SMTP_USER"] = (ts, u.strip())
                    parsed_creds["SMTP_PASS"] = (ts, p.strip())
                    parsed_creds["SMTP_PASSWORD"] = (ts, p.strip())
                if host_port and ":" in host_port:
                    h, port_str = host_port.split(":", 1)
                    parsed_creds["SMTP_HOST"] = (ts, h.strip())
                    parsed_creds["SMTP_PORT"] = (ts, port_str.strip())
            except Exception:
                pass

    for k, (_, v) in parsed_creds.items():
        if k not in resolved and v:
            resolved[k] = v
    return resolved


def load_active_vault_secrets_sync(
    partner_id: str = None,
    user_id: str = None,
) -> dict:
    """Synchronously load active global + optional partner/user secrets from Supabase Vault & platform_vault_secrets."""
    if os.environ.get("TESTING") == "1":
        return {}
    try:
        from app.services.db_pool import exec_sql_sync
    except Exception:
        return {}

    dec_keys = _candidate_vault_decryption_keys()
    entries = []

    try:
        rows = exec_sql_sync(
            """
            SELECT COALESCE(m.secret_key_name, ds.name) AS key_name,
                   ds.decrypted_secret AS val,
                   COALESCE(m.updated_at, ds.updated_at, ds.created_at)::text AS ts,
                   m.user_id::text AS uid
            FROM vault.decrypted_secrets ds
            LEFT JOIN public.vault_secret_metadata m ON m.secret_id = ds.id
            WHERE (COALESCE(m.scope, 'global') = 'global' OR (%s::uuid IS NOT NULL AND m.user_id = %s::uuid))
              AND LOWER(COALESCE(m.status, 'active')) = 'active'
              AND ds.decrypted_secret IS NOT NULL;
            """,
            (user_id, user_id),
        )
        for r in rows or []:
            prio = "2" if (user_id and str(r.get("uid") or "") == str(user_id)) else "0"
            entries.append((f"{prio}_{r.get('ts') or ''}", r.get("key_name"), r.get("val")))
    except Exception:
        pass

    pvs_cond = "(partner_id IS NULL OR (%s::uuid IS NOT NULL AND partner_id = %s::uuid)) AND LOWER(COALESCE(status, 'active')) = 'active' AND encrypted_value IS NOT NULL"
    dec_sp_ok = False
    try:
        rows_sp = exec_sql_sync(
            f"""
            SELECT secret_name AS key_name,
                   public.fn_try_decrypt_vault_value(encrypted_value, %s::text[]) AS val,
                   updated_at::text AS ts,
                   partner_id::text AS pid
            FROM public.platform_vault_secrets
            WHERE {pvs_cond};
            """,
            (dec_keys, partner_id, partner_id),
        )
        for r in rows_sp or []:
            if r.get("val") is not None:
                prio = "1" if (partner_id and str(r.get("pid") or "") == str(partner_id)) else "0"
                entries.append((f"{prio}_{r.get('ts') or ''}", r.get("key_name"), r.get("val")))
        dec_sp_ok = True
    except Exception:
        pass

    if not dec_sp_ok:
        for k in dec_keys:
            try:
                rows2 = exec_sql_sync(
                    f"""
                    SELECT secret_name AS key_name,
                           pgp_sym_decrypt(encrypted_value, %s)::text AS val,
                           updated_at::text AS ts,
                           partner_id::text AS pid
                    FROM public.platform_vault_secrets
                    WHERE {pvs_cond};
                    """,
                    (k, partner_id, partner_id),
                )
                for r in rows2 or []:
                    if r.get("val") is not None:
                        prio = "1" if (partner_id and str(r.get("pid") or "") == str(partner_id)) else "0"
                        entries.append((f"{prio}_{r.get('ts') or ''}", r.get("key_name"), r.get("val")))
                if rows2:
                    break
            except Exception:
                continue

    entries.sort(key=lambda item: item[0])
    return _normalize_vault_secret_map(entries)


def resolve_runtime_ai_vault_secrets_sync(
    user_id: str = None,
    partner_id: str = None,
    force: bool = False,
) -> dict:
    """Short-TTL cached Vault secret map so all FastAPI workers pick up newly saved AI keys immediately."""
    if os.environ.get("TESTING") == "1":
        return {}
    cache_key = f"{user_id or ''}|{partner_id or ''}"
    now = _time.monotonic()
    cached = _VAULT_SECRET_CACHE.get(cache_key)
    if not force and cached and (now - cached[0]) < _VAULT_CACHE_TTL_SECONDS:
        return dict(cached[1])
    resolved = load_active_vault_secrets_sync(partner_id=partner_id, user_id=user_id)
    _VAULT_SECRET_CACHE[cache_key] = (now, dict(resolved))
    if not user_id and not partner_id and resolved:
        apply_vault_secrets_to_env(resolved)
    return resolved


def apply_vault_secrets_to_env(secret_map: dict) -> int:
    """Apply resolved Vault secret dictionary into os.environ and Settings instance."""
    applied = 0
    for name, val_str in (secret_map or {}).items():
        if not name or val_str is None:
            continue
        os.environ[name] = val_str
        if hasattr(settings, name):
            if name == "SMTP_PORT":
                try:
                    setattr(settings, name, int(val_str))
                except Exception:
                    pass
            else:
                setattr(settings, name, val_str)
        applied += 1
    return applied


async def sync_vault_secrets_to_environ():
    """Fetch decrypted secrets from both Supabase Vault and platform_vault_secrets into os.environ & settings."""
    import asyncio
    invalidate_vault_secret_cache()
    try:
        resolved = await asyncio.to_thread(load_active_vault_secrets_sync)
        if not resolved:
            sb = get_supabase()
            res = await sb.rpc("get_all_decrypted_secrets").aexecute()
            if res.data:
                entries = []
                for item in res.data:
                    if item.get("scope", "global") != "global":
                        continue
                    name = item.get("secret_key_name") or item.get("secret_name") or item.get("name")
                    val = item.get("decrypted_value") or item.get("secret_value")
                    entries.append(("", name, val))
                resolved = _normalize_vault_secret_map(entries)
        if resolved:
            synced_count = apply_vault_secrets_to_env(resolved)
            print(f"[Vault Sync] Successfully synchronized {synced_count} global secrets from Vault to environment.", flush=True)
            return True
        print("[Vault Sync] No secrets found in Vault.", flush=True)
        return False
    except Exception as e:
        print(f"[Vault Sync] Failed to sync secrets from Vault: {e}", flush=True)
        return False


async def start_vault_sync_scheduler(interval: int = 120):
    """Background task that runs in every worker to keep vault secrets synchronized."""
    import asyncio
    print(f"[Vault Sync Scheduler] Started with interval of {interval} seconds.", flush=True)
    # Perform initial sync immediately
    try:
        await sync_vault_secrets_to_environ()
    except Exception as e:
        print(f"[Vault Sync Scheduler] Initial sync failed: {e}", flush=True)

    while True:
        await asyncio.sleep(interval)
        try:
            await sync_vault_secrets_to_environ()
        except Exception as e:
            print(f"[Vault Sync Scheduler] Error during synchronization loop: {e}", flush=True)

