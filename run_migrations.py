#!/usr/bin/env python3
"""
EduSHAMIIT Database Migration Runner
------------------------------------
Usage:
    python run_migrations.py                  # Apply pending migrations using auto-detected DB URL
    python run_migrations.py -reapply         # Remove existing tables/SPs and reapply all migrations from scratch
    python run_migrations.py <DATABASE_URL>   # Specify explicit PostgreSQL connection URL
    python run_migrations.py <DATABASE_URL> -reapply

Scans, applies, and tracks SQL migration files in numerical order.
"""

import os
import sys
import glob
import hashlib
import re
import time
from urllib.parse import urlparse, urlunparse, quote

# Ensure standard output doesn't crash on Windows cp1252 encoding
if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

try:
    import psycopg2
except ImportError:
    print("[ERROR] psycopg2 not installed. Run: pip install psycopg2-binary")
    sys.exit(1)


MIGRATIONS_DIR = os.path.join(
    os.path.dirname(os.path.abspath(__file__)),
    "EduSHAMIIT Database",
    "edushamiit-db",
    "migrations",
)


def load_env_file(filepath: str) -> dict:
    """Parse key-value pairs from a .env file."""
    env = {}
    if not os.path.isfile(filepath):
        return env
    try:
        with open(filepath, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                if "=" in line:
                    k, v = line.split("=", 1)
                    k = k.strip()
                    v = v.strip().strip("'\"")
                    env[k] = v
    except Exception:
        pass
    return env


def _replace_dsn_user(dsn: str, new_user: str, new_password: str = None) -> str:
    """Return a copy of dsn with its username (and optionally password) replaced."""
    try:
        parsed = urlparse(dsn)
        if not parsed.scheme or not parsed.hostname:
            return dsn
        pwd = new_password if new_password is not None else (parsed.password or "")
        user_enc = quote(new_user, safe="")
        pwd_enc = quote(pwd, safe="") if pwd else ""
        auth = f"{user_enc}:{pwd_enc}@" if pwd_enc else f"{user_enc}@"
        host_part = f"[{parsed.hostname}]" if ":" in parsed.hostname else parsed.hostname
        port_part = f":{parsed.port}" if parsed.port else ""
        return urlunparse((
            parsed.scheme,
            f"{auth}{host_part}{port_part}",
            parsed.path,
            parsed.params,
            parsed.query,
            parsed.fragment,
        ))
    except Exception:
        return dsn


def _role_info(conn) -> tuple:
    """Return (current_user, is_superuser) for an open connection."""
    with conn.cursor() as cur:
        cur.execute("""
            SELECT current_user, COALESCE(r.rolsuper, FALSE)
            FROM pg_roles r
            WHERE r.rolname = current_user;
        """)
        row = cur.fetchone()
        return (row[0], bool(row[1])) if row else ("unknown", False)


def resolve_database_url() -> str:
    """Determine the database connection URL from CLI, environment, or .env."""
    root_dir = os.path.dirname(os.path.abspath(__file__))
    root_env = load_env_file(os.path.join(root_dir, ".env"))
    backend_env = load_env_file(os.path.join(root_dir, "EduSHAMIIT Backend", ".env"))

    merged_env = {**root_env, **backend_env, **os.environ}

    pg_password = merged_env.get("POSTGRES_PASSWORD", "eduSHAMIIT2026_pg")
    pg_db = merged_env.get("POSTGRES_DB", "postgres")
    pg_host = merged_env.get("POSTGRES_HOST")
    pg_port = merged_env.get("POSTGRES_PORT", "5432")
    env_dsn = merged_env.get("DATABASE_URL")

    # Prefer supabase_admin (true superuser owning initialized Supabase/app objects)
    # before falling back to postgres, across container DNS (db) and local host ports.
    candidates = []
    if env_dsn:
        candidates.append(_replace_dsn_user(env_dsn, "supabase_admin"))
        if pg_password:
            candidates.append(_replace_dsn_user(env_dsn, "supabase_admin", pg_password))
        candidates.append(env_dsn)

    if pg_host and pg_host != "/var/run/postgresql":
        candidates.append(f"postgresql://supabase_admin:{quote(pg_password, safe='')}@{pg_host}:{pg_port}/{pg_db}")
        candidates.append(f"postgresql://postgres:{quote(pg_password, safe='')}@{pg_host}:{pg_port}/{pg_db}")

    candidates.extend([
        f"postgresql://supabase_admin:{quote(pg_password, safe='')}@db:5432/{pg_db}",
        f"postgresql://postgres:{quote(pg_password, safe='')}@db:5432/{pg_db}",
        f"postgresql://supabase_admin:{quote(pg_password, safe='')}@127.0.0.1:54322/{pg_db}",
        f"postgresql://postgres:{quote(pg_password, safe='')}@127.0.0.1:54322/{pg_db}",
        f"postgresql://supabase_admin:{quote(pg_password, safe='')}@localhost:54322/{pg_db}",
        f"postgresql://postgres:{quote(pg_password, safe='')}@localhost:54322/{pg_db}",
        f"postgresql://supabase_admin:{quote(pg_password, safe='')}@127.0.0.1:5432/{pg_db}",
        f"postgresql://postgres:{quote(pg_password, safe='')}@127.0.0.1:5432/{pg_db}",
    ])

    seen = set()
    for dsn in candidates:
        if not dsn or dsn in seen:
            continue
        seen.add(dsn)
        try:
            test_conn = psycopg2.connect(dsn, connect_timeout=3)
            test_conn.close()
            return dsn
        except Exception:
            continue

    # Fallback default
    return f"postgresql://supabase_admin:{quote(pg_password, safe='')}@127.0.0.1:54322/{pg_db}"


def get_connection(dsn: str, retries: int = 10, delay: float = 3.0):
    """Connect to PostgreSQL with autocommit enabled, retrying if DB is starting up."""
    root_dir = os.path.dirname(os.path.abspath(__file__))
    root_env = load_env_file(os.path.join(root_dir, ".env"))
    backend_env = load_env_file(os.path.join(root_dir, "EduSHAMIIT Backend", ".env"))
    merged_env = {**root_env, **backend_env, **os.environ}
    pg_password = merged_env.get("POSTGRES_PASSWORD")

    last_err = None
    for attempt in range(1, retries + 1):
        try:
            conn = psycopg2.connect(dsn, connect_timeout=5)
            conn.autocommit = True
            cur_user, is_super = _role_info(conn)

            # In Supabase Postgres, 'postgres' may lack rolsuper=true and fail DDL ownership
            # checks on tables/functions created by 'supabase_admin'. Automatically upgrade
            # to 'supabase_admin' when reachable with superuser privileges.
            if not is_super or cur_user != "supabase_admin":
                upgrade_dsns = [_replace_dsn_user(dsn, "supabase_admin")]
                if pg_password:
                    upgrade_dsns.append(_replace_dsn_user(dsn, "supabase_admin", pg_password))
                for upg_dsn in upgrade_dsns:
                    if not upg_dsn or upg_dsn == dsn:
                        continue
                    try:
                        supa_conn = psycopg2.connect(upg_dsn, connect_timeout=4)
                        supa_conn.autocommit = True
                        supa_user, supa_super = _role_info(supa_conn)
                        if supa_super and (not is_super or supa_user == "supabase_admin"):
                            conn.close()
                            conn = supa_conn
                            dsn = upg_dsn
                            cur_user, is_super = supa_user, supa_super
                            print("[OK] Selected superuser role 'supabase_admin' for migration DDL")
                            break
                        supa_conn.close()
                    except Exception:
                        continue

            masked_dsn = re.sub(r":([^@]+)@", r":****@", dsn)
            print(f"[OK] Connected to database: {masked_dsn} (role={cur_user}, superuser={is_super})")
            if not is_super:
                print(f"[WARN] Connected role '{cur_user}' is not a superuser; ALTER/DROP on foreign-owned objects may fail.")
            return conn
        except Exception as e:
            last_err = e
            if attempt < retries:
                print(f"[WAIT] Waiting for database to be ready (attempt {attempt}/{retries})...")
                time.sleep(delay)
    print(f"[ERROR] Connection failed after {retries} attempts: {last_err}")
    sys.exit(1)


def clean_public_schema(conn):
    """
    Remove all existing user tables, views, materialized views, stored procedures,
    functions, user-defined types, and sequences in schema 'public'.
    Preserves PostgreSQL extensions (e.g. pgvector, uuid-ossp, pgcrypto).
    """
    print("\n" + "=" * 60)
    print("🔄 Removing existing tables, views, and stored procedures/functions...")
    print("=" * 60)

    clean_sql = """
    DO $$
    DECLARE
        r RECORD;
    BEGIN
        -- 1. Drop all Views in public (except those from extensions)
        FOR r IN (
            SELECT v.table_name 
            FROM information_schema.views v
            WHERE v.table_schema = 'public'
              AND NOT EXISTS (
                  SELECT 1 FROM pg_depend d 
                  JOIN pg_extension e ON d.refobjid = e.oid 
                  JOIN pg_class c ON d.objid = c.oid 
                  WHERE c.relname = v.table_name AND d.deptype = 'e'
              )
        ) LOOP
            EXECUTE 'DROP VIEW IF EXISTS public.' || quote_ident(r.table_name) || ' CASCADE';
        END LOOP;

        -- 2. Drop all Materialized Views in public
        FOR r IN (
            SELECT matviewname FROM pg_matviews WHERE schemaname = 'public'
        ) LOOP
            EXECUTE 'DROP MATERIALIZED VIEW IF EXISTS public.' || quote_ident(r.matviewname) || ' CASCADE';
        END LOOP;

        -- 3. Drop all Tables in public (except extension tables)
        FOR r IN (
            SELECT t.tablename 
            FROM pg_tables t
            WHERE t.schemaname = 'public'
              AND NOT EXISTS (
                  SELECT 1 FROM pg_depend d 
                  JOIN pg_extension e ON d.refobjid = e.oid 
                  JOIN pg_class c ON d.objid = c.oid 
                  WHERE c.relname = t.tablename AND d.deptype = 'e'
              )
        ) LOOP
            EXECUTE 'DROP TABLE IF EXISTS public.' || quote_ident(r.tablename) || ' CASCADE';
        END LOOP;

        -- 4. Drop all Routines (Functions & Procedures) in public not owned by extensions
        FOR r IN (
            SELECT p.proname, pg_catalog.pg_get_function_identity_arguments(p.oid) AS args,
                   CASE WHEN p.prokind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END AS kind
            FROM pg_proc p
            JOIN pg_namespace n ON p.pronamespace = n.oid
            WHERE n.nspname = 'public'
              AND NOT EXISTS (
                  SELECT 1 FROM pg_depend d 
                  WHERE d.objid = p.oid AND d.deptype = 'e'
              )
        ) LOOP
            EXECUTE 'DROP ' || r.kind || ' IF EXISTS public.' || quote_ident(r.proname) || '(' || r.args || ') CASCADE';
        END LOOP;

        -- 5. Drop all User-defined Types & Enums in public not owned by extensions
        FOR r IN (
            SELECT t.typname
            FROM pg_type t
            JOIN pg_namespace n ON t.typnamespace = n.oid
            WHERE n.nspname = 'public'
              AND t.typtype IN ('e', 'c', 'd')
              AND NOT EXISTS (
                  SELECT 1 FROM pg_depend d 
                  WHERE d.objid = t.oid AND d.deptype = 'e'
              )
        ) LOOP
            EXECUTE 'DROP TYPE IF EXISTS public.' || quote_ident(r.typname) || ' CASCADE';
        END LOOP;

        -- 6. Drop all Sequences in public not owned by extensions
        FOR r IN (
            SELECT sequence_name 
            FROM information_schema.sequences 
            WHERE sequence_schema = 'public'
        ) LOOP
            EXECUTE 'DROP SEQUENCE IF EXISTS public.' || quote_ident(r.sequence_name) || ' CASCADE';
        END LOOP;
    END $$;
    """

    with conn.cursor() as cur:
        cur.execute(clean_sql)
        # Drop tracking table to allow complete re-execution
        cur.execute("DROP TABLE IF EXISTS public.schema_migrations CASCADE;")
        # Clear vault secrets if vault schema is present
        cur.execute("""
            DO $$ 
            BEGIN 
                IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'vault' AND table_name = 'secrets') THEN
                    DELETE FROM vault.secrets;
                END IF;
            END $$;
        """)
        # Clear auth.users if auth schema is present to avoid orphaned auth users
        cur.execute("""
            DO $$ 
            BEGIN 
                IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'auth' AND table_name = 'users') THEN
                    DELETE FROM auth.users;
                END IF;
            END $$;
        """)
        # Ensure schema grants are intact
        cur.execute("""
            GRANT USAGE, CREATE ON SCHEMA public TO postgres;
            GRANT USAGE, CREATE ON SCHEMA public TO anon;
            GRANT USAGE, CREATE ON SCHEMA public TO authenticated;
            GRANT USAGE, CREATE ON SCHEMA public TO service_role;
            GRANT ALL ON SCHEMA public TO supabase_admin;
        """)

    print("[OK] Existing tables, views, and stored procedures/functions cleanly removed.")


def ensure_tracking_table(conn):
    """Ensure public schema permissions and create schema_migrations table if it doesn't exist."""
    with conn.cursor() as cur:
        try:
            cur.execute("""
                CREATE SCHEMA IF NOT EXISTS public;
                ALTER TABLE IF EXISTS public.lookup_keys ALTER COLUMN created_by DROP NOT NULL;
                ALTER TABLE IF EXISTS public.lookup_values ALTER COLUMN created_by DROP NOT NULL;
                REVOKE CREATE ON SCHEMA public FROM PUBLIC, anon, authenticated;
                GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
                GRANT ALL ON SCHEMA public TO postgres;
                GRANT ALL ON SCHEMA public TO service_role;
                GRANT ALL ON SCHEMA public TO supabase_admin;
            """)
        except Exception:
            pass
        cur.execute("""
            CREATE TABLE IF NOT EXISTS public.schema_migrations (
                version VARCHAR(255) PRIMARY KEY,
                applied_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
                checksum TEXT
            );
            ALTER TABLE public.schema_migrations ADD COLUMN IF NOT EXISTS checksum TEXT;
            REVOKE ALL ON TABLE public.schema_migrations FROM PUBLIC, anon, authenticated;
            GRANT ALL ON TABLE public.schema_migrations TO postgres;
            GRANT ALL ON TABLE public.schema_migrations TO service_role;
            GRANT ALL ON TABLE public.schema_migrations TO supabase_admin;
        """)
    print("[OK] schema_migrations tracking table ready")


def get_applied_migrations(conn):
    """Return dict mapping applied migration filenames -> stored checksum (or None)."""
    with conn.cursor() as cur:
        cur.execute("SELECT version, checksum FROM public.schema_migrations")
        return {row[0]: row[1] for row in cur.fetchall()}


CONSOLIDATED_BASELINE_FILES = [
    "001_extensions_schemas_types_and_helpers.sql",
    "002_core_tenants_auth_rbac_and_lookups.sql",
    "003_academics_lms_exams_and_results.sql",
    "004_finance_fees_salary_subscriptions_and_payments.sql",
    "005_campus_hostel_library_inventory_and_transport.sql",
    "006_collaboration_chat_work_hr_and_ops.sql",
    "007_constraints_and_indexes.sql",
    "008a_core_and_platform_functions.sql",
    "008b_domain_stored_procedures.sql",
    "008c_views_triggers_storage_and_realtime.sql",
    "009_rls_policies_and_grants.sql",
    "010_system_configuration_lookups_and_examples.sql",
]


def reconcile_legacy_baseline(conn, applied: set) -> set:
    """
    When running against an existing database initialized before migration consolidation,
    detect legacy migration history (001_enable_extensions.sql .. 710_...) + existing core
    tables and stamp the consolidated baseline files cleanly without re-executing them.
    """
    if "001_extensions_schemas_types_and_helpers.sql" in applied:
        return applied

    has_legacy = (
        "001_enable_extensions.sql" in applied
        or "658_platform_identity_and_rbac_schema.sql" in applied
        or len(applied) >= 20
    )
    if not has_legacy:
        return applied

    with conn.cursor() as cur:
        cur.execute("SELECT to_regclass('public.institutes') IS NOT NULL AND to_regclass('public.profiles') IS NOT NULL;")
        schema_present = bool(cur.fetchone()[0])
        if not schema_present:
            return applied
        for fname in CONSOLIDATED_BASELINE_FILES:
            fpath = os.path.join(MIGRATIONS_DIR, fname)
            if os.path.isfile(fpath):
                with open(fpath, "rb") as bf:
                    fhash = hashlib.sha256(bf.read()).hexdigest()
                cur.execute(
                    """
                    INSERT INTO public.schema_migrations (version, checksum)
                    VALUES (%s, %s)
                    ON CONFLICT (version) DO UPDATE
                    SET checksum = COALESCE(public.schema_migrations.checksum, EXCLUDED.checksum)
                    """,
                    (fname, fhash),
                )
        cur.execute("SELECT version, checksum FROM public.schema_migrations")
        updated = {row[0]: row[1] for row in cur.fetchall()}
    print("[OK] Reconciled legacy migration history with consolidated baseline files.")
    return updated


def _requires_autocommit(sql: str) -> bool:
    return bool(re.search(r"\b(CONCURRENTLY|VACUUM)\b", sql, re.IGNORECASE))


def apply_migration(conn, filepath: str, record: bool = True) -> tuple:
    """Apply a single migration file inside a transaction unless DDL requires autocommit."""
    filename = os.path.basename(filepath)
    with open(filepath, "r", encoding="utf-8", errors="ignore") as f:
        sql = f.read()

    if not sql.strip():
        return True, "empty file"

    digest = hashlib.sha256(sql.encode("utf-8")).hexdigest()
    use_auto = _requires_autocommit(sql)
    try:
        conn.autocommit = use_auto
        with conn.cursor() as cur:
            cur.execute(sql)
            if record:
                cur.execute(
                    """
                    INSERT INTO public.schema_migrations (version, checksum)
                    VALUES (%s, %s)
                    ON CONFLICT (version) DO UPDATE
                    SET checksum = EXCLUDED.checksum, applied_at = NOW()
                    """,
                    (filename, digest),
                )
        if not use_auto:
            conn.commit()
        return True, ""
    except Exception as e:
        err_msg = str(e).strip().split("\n")[0]
        if not use_auto:
            try:
                conn.rollback()
            except Exception:
                pass
        return False, err_msg
    finally:
        conn.autocommit = True


def main():
    args = sys.argv[1:]
    reapply = False
    check_only = "--check" in args
    dry_run = "--dry-run" in args
    custom_dsn = None

    for arg in args:
        if arg.lower() in ("-reapply", "--reapply", "-r", "--reset", "-clean", "--clean"):
            reapply = True
        elif arg.startswith("postgresql://") or arg.startswith("postgres://"):
            custom_dsn = arg

    def _natural_sort_key(path: str):
        base = os.path.basename(path)
        m = re.match(r'^(\d+)([a-zA-Z]*)_(.*)$', base)
        if m:
            return (0, int(m.group(1)), m.group(2), m.group(3))
        return (1, 0, '', base)

    migration_files = sorted(glob.glob(os.path.join(MIGRATIONS_DIR, "*.sql")), key=_natural_sort_key)

    legacy_dup_prefixes = {"045", "061", "103"}
    seen_prefixes = {}
    for fp in migration_files:
        bn = os.path.basename(fp)
        pm = re.match(r'^(\d+)_', bn)
        if pm:
            pfx = pm.group(1)
            if pfx in seen_prefixes and pfx not in legacy_dup_prefixes:
                raise RuntimeError(f"Duplicate migration prefix '{pfx}': {seen_prefixes[pfx]} and {bn}")
            seen_prefixes[pfx] = bn

    if not migration_files:
        print(f"[ERROR] No migration files found in {MIGRATIONS_DIR}")
        sys.exit(1)

    if check_only:
        print(f"[DB] Validation OK: {len(migration_files)} migration file(s) checked with zero unexpected prefix conflicts.")
        return

    if custom_dsn:
        dsn = custom_dsn
    else:
        print("[INFO] Auto-resolving PostgreSQL database connection...")
        dsn = resolve_database_url()

    conn = get_connection(dsn)
    with conn.cursor() as lock_cur:
        lock_cur.execute("SELECT pg_advisory_lock(hashtext('edushamiit_migrations'));")

    try:
        if reapply:
            clean_public_schema(conn)

        ensure_tracking_table(conn)
        applied = get_applied_migrations(conn)
        if not reapply:
            applied = reconcile_legacy_baseline(conn, applied)

        pending = []
        for filepath in migration_files:
            filename = os.path.basename(filepath)
            if filename in applied and not reapply:
                with open(filepath, "rb") as mf:
                    cur_hash = hashlib.sha256(mf.read()).hexdigest()
                if applied[filename] and applied[filename] != cur_hash:
                    print(f"[WARN] Checksum drift detected for already-applied migration: {filename}")
                continue
            pending.append(filepath)

        if dry_run:
            print(f"[INFO] Dry run: {len(pending)} pending migration(s) out of {len(migration_files)}")
            for fp in pending:
                print(f"  - {os.path.basename(fp)}")
            return

        print(f"\n[INFO] Found {len(migration_files)} migration files")
        print(f"[INFO] Already applied (recorded): {len(applied)}")
        print(f"[INFO] Pending: {len(pending)}\n")

        results = {"skipped": len(migration_files) - len(pending), "applied": 0, "failed": 0, "errors": []}

        for filepath in pending:
            filename = os.path.basename(filepath)
            print(f"Applying: {filename}... ", end="", flush=True)
            success, err = apply_migration(conn, filepath)
            if success:
                print("Done")
                results["applied"] += 1
            else:
                print(f"Failed ({err})")
                results["failed"] += 1
                results["errors"].append((filename, err))

        print(f"\n{'='*55}")
        print("MIGRATION SUMMARY")
        print(f"   Total migrations: {len(migration_files)}")
        print(f"   Skipped (already applied): {results['skipped']}")
        print(f"   Successfully applied: {results['applied']}")
        print(f"   Failed: {results['failed']}")
        if results["errors"]:
            print("\nErrors encountered:")
            for fn, err in results["errors"][:10]:
                print(f"   - {fn}: {err}")
        print(f"{'='*55}")

        if results["failed"] > 0:
            print("\n[WARN] Some migrations encountered errors. Review details above.")
            sys.exit(1)
        else:
            print("\n[OK] All migrations completed successfully!")
    finally:
        try:
            conn.autocommit = True
            with conn.cursor() as lock_cur:
                lock_cur.execute("SELECT pg_advisory_unlock(hashtext('edushamiit_migrations'));")
        except Exception:
            pass
        conn.close()


if __name__ == "__main__":
    main()