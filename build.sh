#!/usr/bin/env bash
# build.sh — rebuilds the whole ticket database from empty.
#
#   createdb ticketdb          # once; the database itself must exist
#   ./build.sh                 # or:  ./build.sh mydb
#
# 00_reset.sql drops only this project's schema and roles, so the build always
# starts from empty even on a database that holds other work.
#
# 05_security.sql creates the roles, so run this as a superuser:
#   PGUSER=postgres ./build.sh ticketdb
#
# psql is not on PATH in cmd on Windows, so its location can be given:
#   PSQL="/c/Program Files/PostgreSQL/18/bin/psql.exe" ./build.sh
#
# Every file runs with ON_ERROR_STOP=1: the first error stops the build and
# this script exits non-zero.

set -e

# Every file here is UTF-8. On Windows psql takes its client encoding from the
# console code page - WIN1254 on a Turkish system - and then the Turkish names
# in the sample data either stop the build or, worse, go in silently wrong.
export PGCLIENTENCODING=UTF8

DB=${1:-ticketdb}
PSQL=${PSQL:-psql}
HERE=$(dirname "$0")

for f in 00_reset 01_schema 02_functions 03_triggers 04_views 05_security 06_seed 07_indexes; do
    # the Final files do not exist yet; skip whatever is not there
    if [ -f "$HERE/sql/$f.sql" ]; then
        echo "--- $f"
        "$PSQL" -v ON_ERROR_STOP=1 -q -d "$DB" -f "$HERE/sql/$f.sql"
    fi
done

# the planner needs fresh statistics before the Part F measurements
echo "--- analyze"
"$PSQL" -q -d "$DB" -c 'ANALYZE'

echo "done in ${SECONDS}s"
