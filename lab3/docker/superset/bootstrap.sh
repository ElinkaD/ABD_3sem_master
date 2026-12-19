#!/bin/sh
set -eu
superset db upgrade
superset fab create-admin --username "$SUPERSET_ADMIN_USER" --firstname Lab --lastname Admin \
  --email admin@lab3.local --password "$SUPERSET_ADMIN_PASSWORD" || true
superset init
exec superset run -h 0.0.0.0 -p 8088 --with-threads
