#!/usr/bin/env bash
# Crea una base de datos local limpia, aplica las migraciones y corre las pruebas.
# Uso: PGHOST=... PGPORT=... PGUSER=postgres ./supabase/tests/correr_pruebas.sh
set -euo pipefail
cd "$(dirname "$0")/.."
DB=stx_pruebas
dropdb --if-exists "$DB" && createdb "$DB"
run() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$1"; }
run tests/00_simular_supabase.sql
for f in migrations/*.sql; do echo "-> $f"; run "$f"; done
run tests/01_pruebas_aceptacion.sql
