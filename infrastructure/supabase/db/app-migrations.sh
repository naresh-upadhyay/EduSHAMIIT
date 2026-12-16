#!/bin/bash
set -e

echo ">>> Checking internal Supabase database..."
PGPASSWORD="$POSTGRES_PASSWORD" psql -v ON_ERROR_STOP=0 --username "supabase_admin" --dbname "postgres" <<EOSQL
  CREATE DATABASE _supabase;
EOSQL

echo ">>> Ensuring public schema, tracking table and search_path..."
PGPASSWORD="$POSTGRES_PASSWORD" psql -v ON_ERROR_STOP=0 --username "supabase_admin" --dbname "$POSTGRES_DB" <<EOSQL
  CREATE SCHEMA IF NOT EXISTS public;
  GRANT ALL ON SCHEMA public TO postgres;
  GRANT ALL ON SCHEMA public TO anon;
  GRANT ALL ON SCHEMA public TO authenticated;
  GRANT ALL ON SCHEMA public TO service_role;
  ALTER ROLE supabase_admin SET search_path TO "\$user", public, auth, extensions, storage;
  CREATE TABLE IF NOT EXISTS public.schema_migrations (
      version VARCHAR(255) PRIMARY KEY,
      applied_at TIMESTAMPTZ DEFAULT NOW()
  );
  DO \$\$
  BEGIN
      IF to_regclass('storage.buckets') IS NOT NULL
         AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='public') THEN
          INSERT INTO storage.buckets (id, name, public, file_size_limit)
          VALUES ('live-classes', 'live-classes', true, 5368709120)
          ON CONFLICT (id) DO UPDATE SET public = true, file_size_limit = 5368709120;
      END IF;
  END \$\$;
EOSQL

echo ">>> Running EduSHAMIIT consolidated baseline migrations (001-010)..."

if [ -d "/docker-entrypoint-initdb.d/app-migrations" ]; then
    for f in $(ls /docker-entrypoint-initdb.d/app-migrations/*.sql | sort); do
        fname=$(basename "$f")
        echo ">>> Executing $fname..."
        PGPASSWORD="$POSTGRES_PASSWORD" psql -v ON_ERROR_STOP=1 --username "supabase_admin" --dbname "$POSTGRES_DB" -f "$f"
        PGPASSWORD="$POSTGRES_PASSWORD" psql -v ON_ERROR_STOP=1 --username "supabase_admin" --dbname "$POSTGRES_DB" \
            -c "INSERT INTO public.schema_migrations (version) VALUES ('$fname') ON CONFLICT (version) DO NOTHING;"
    done
else
    echo ">>> No app-migrations directory found, skipping."
fi

echo ">>> App migrations completed."
