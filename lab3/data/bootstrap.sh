#!/bin/sh
set -eu
for file in /bootstrap/schemas/*.sql /bootstrap/seeds/*.sql /bootstrap/views/*.sql; do
  psql -X -v ON_ERROR_STOP=1 -1 -f "$file"
done
