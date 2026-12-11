# Optional Demo Seeds (`seeds/demo/`)

These scripts contain sample institutes, demo student/teacher profiles, hostel admissions, library catalogs, inventory records, and sample messages.

They are **not** executed automatically on new server deployments (`run_migrations.py`, `setup.sh`, or Docker `app-migrations.sh`). Only core system configuration, roles/permissions, canonical lookups, and <= 3 starter examples per category run automatically via `migrations/`.

To populate a local development/demo sandbox manually after initial setup, run selected SQL scripts from this folder against your target database.
