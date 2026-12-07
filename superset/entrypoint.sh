#!/bin/sh
# metadata DB (SQLite), admin user from env (demo: admin / admin), then provision IRIS + dashboard once the server answers
set -e
superset db upgrade
superset fab create-admin --username "${SUPERSET_ADMIN_USER:-admin}" --password "${SUPERSET_ADMIN_PASSWORD:-admin}" \
  --firstname Sam --lastname Warehouse --email sam@freshhold.local || true
superset init
python /app/freshhold/provision.py &
exec /usr/bin/run-server.sh
