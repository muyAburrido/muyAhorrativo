#!/usr/bin/env bash
# Prepara un PostgreSQL local (Linux) que imita a Supabase para las pruebas de pruebas/e2e.js.
# Crea la base plantilla "ma_base" con los scripts 01 a 06 y datos de prueba (sin el 07:
# la prueba lo ejecuta ella misma). Uso: bash pruebas/preparar_base.sh
set -euo pipefail
cd "$(dirname "$0")/.."
PGDIR=${PGDIR:-/var/tmp/ma-pg}; BIN=$(ls -d /usr/lib/postgresql/*/bin | tail -1)
mkdir -p "$PGDIR"; chown postgres "$PGDIR"
if [ ! -f "$PGDIR/data/PG_VERSION" ]; then su postgres -c "$BIN/initdb -D $PGDIR/data -U postgres -A trust" >/dev/null; fi
su postgres -c "$BIN/pg_ctl -D $PGDIR/data -o '-p 54329 -k $PGDIR' -l $PGDIR/log status" >/dev/null || \
  su postgres -c "$BIN/pg_ctl -D $PGDIR/data -o '-p 54329 -k $PGDIR' -l $PGDIR/log -w start" >/dev/null
P="psql -h $PGDIR -p 54329 -U postgres -v ON_ERROR_STOP=1 -q"
$P -d postgres -c "DO \$\$BEGIN CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END\$\$" \
  -c 'DROP DATABASE IF EXISTS ma_base WITH (FORCE)' -c 'CREATE DATABASE ma_base'
$P -d ma_base -c 'GRANT USAGE ON SCHEMA public TO anon, authenticated; ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated;' \
  -f scripts/01_crear_esquema.sql -f scripts/03_politicas_y_categorias.sql -f scripts/04_cambios_version2.sql \
  -f scripts/05_fecha_vencimiento.sql -f scripts/06_cierre_de_mes.sql -f pruebas/datos_prueba.sql 2>&1 | grep -v NOTICE || true
echo "Base ma_base lista en $PGDIR (puerto 54329)."
