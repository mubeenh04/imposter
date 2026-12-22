#!/usr/bin/env bash
# Runs every database test on a throwaway local Postgres (16 or newer), then deletes it.
# Needs the Postgres server programs. Nothing here touches the real Supabase project.
set -euo pipefail
cd "$(dirname "$0")"
bin=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1 || true); bin=${bin:-$(dirname "$(command -v initdb)")}
work=$(mktemp -d); port=${PORT:-5544}
as=(); if [ "$(id -u)" = 0 ]; then chown postgres "$work"; as=(runuser -u postgres --); fi
stop() { (cd / && "${as[@]}" "$bin/pg_ctl" -D "$work/db" -m immediate stop >/dev/null 2>&1) || true; rm -rf "$work"; }
trap stop EXIT
(cd / && "${as[@]}" "$bin/initdb" -D "$work/db" -E UTF8 --locale=C.UTF-8 -U postgres -A trust >/dev/null
 "${as[@]}" "$bin/pg_ctl" -D "$work/db" -o "-p $port -k $work -c listen_addresses=''" -w -l "$work/log" start >/dev/null)
sql() { "${as[@]}" "$bin/psql" -X -q -h "$work" -p "$port" -U postgres -d "$1" -v ON_ERROR_STOP=1 2>&1; }

# A fresh database with every migration in it
build() {
  echo "create database \"$1\"" | sql postgres
  for file in local_supabase_stub.sql ../migrations/*.sql; do
    if grep -q 'pg_cron' "$file"; then continue; fi   # the timer only exists on Supabase
    sql "$1" < "$file" > "$work/out" || { cat "$work/out"; echo "$file did not apply"; exit 1; }
  done
}

for db in 01_schema_test 02_functions_test race; do build "$db"; done

# The three run side by side, each in its own database.
(sql 01_schema_test < 01_schema_test.sql > "$work/01" || echo 'ERROR: stopped early' >> "$work/01") &
(sql 02_functions_test < 02_functions_test.sql > "$work/02" || echo 'ERROR: stopped early' >> "$work/02") &
(WORK="$work" PORT="$port" BIN="$bin" ./03_race_test.sh > "$work/03" 2>&1 || echo 'ERROR: race test failed' >> "$work/03") &
wait

failed=0
for n in 01 02 03; do
  echo "== $(ls "$n"_*)"
  if grep 'FAIL\|ERROR' "$work/$n"; then failed=1; fi
  grep ' passed, \|^NOTICE:  over ' "$work/$n" || echo "$(grep -c 'PASS' "$work/$n" || true) passed"
done
exit $failed
