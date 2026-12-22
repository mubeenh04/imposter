#!/usr/bin/env bash
# 14 phones tapping at the same instant, over separate connections. Run by run.sh.
set -euo pipefail
as=(); if [ "$(id -u)" = 0 ]; then as=(runuser -u postgres --); fi
db() { "${as[@]}" "$BIN/psql" -X -q -A -t -h "$WORK" -p "$PORT" -U postgres -d race -v ON_ERROR_STOP=1 "$@"; }
fails=0
ok() { if [ "$1" = "$2" ]; then echo "PASS: $3"; else echo "FAIL: $3 (wanted $2, got $1)"; fails=1; fi; }
# together <sql with N for the phone number> : every phone runs it at the same moment
together() {
  local at; at=$(db -c "select clock_timestamp() + interval '0.4 seconds'")
  for n in $(seq 1 14); do
    db >> "$WORK/taps" 2>&1 <<SQL &
select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-' || lpad('$n', 12, '0'), false) \g /dev/null
set role authenticated;
select pg_sleep(greatest(0, extract(epoch from '$at'::timestamptz - clock_timestamp()))) \g /dev/null
select ${1//PHONE/$n};
SQL
  done
  wait
}
db -c "insert into auth.users (id) select ('a0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid from generate_series(1, 14) n"
db -c "insert into public.words (list_id, text) select id, 'Word ' || i from public.word_lists, generate_series(1, 30) i where name = 'Films'"

: > "$WORK/taps"; together "public.create_room('Friday lot', 'fridaylot', 'PPHONE')"
ok "$(grep -c '"ok"' "$WORK/taps") $(grep -c '"taken"' "$WORK/taps")" "1 13" "14 phones start a room with one code: one gets it"
room=$(db -c "select id from public.rooms"); owner=$(db -c "select right(created_by::text, 12)::int from public.rooms")
together "public.add_me('$room', 'PPHONE')"
ok "$(db -c "select count(*) from public.room_members where in_lobby")" 14 "14 phones join at once"
ok "$(db -c "select count(*) from public.room_members where user_id = 'a0000000-0000-0000-0000-$(printf %012d "$owner")'")" 1 "a phone never ends up with two names"

for round in 1 2 3 4 5 6; do
  : > "$WORK/taps"; together "public.deal('$room')"
  ok "$(grep -c '"ok"' "$WORK/taps") $(grep -c '"game_running"' "$WORK/taps") $(db -c "select count(*) from public.games where phase = 'clues'")" "1 13 1" "round $round: everyone taps Deal, one game starts"
  game=$(db -c "select id from public.games where phase = 'clues'")
  if [ "$round" = 6 ]; then
    : > "$WORK/taps"; together "case when PHONE % 2 = 0 then public.word_said('$game') else public.open_vote('$game') end"
    ok "$(grep -c '"ok"' "$WORK/taps") $(db -c "select count(*) from public.games where id = '$game' and (phase = 'voting') = (ended_by is null)")" "1 1" "round $round: Word said and Open the vote at once, only the first counts"
    continue
  fi
  together "public.open_vote('$game')"
  a=$(db -c "select member_id from public.game_players where game_id = '$game' order by member_id limit 1")
  b=$(db -c "select member_id from public.game_players where game_id = '$game' order by member_id offset 1 limit 1")
  me="(select id from public.room_members where user_id = auth.uid() and room_id = '$room')"
  : > "$WORK/taps"
  together "public.pick('$game', 1, 1, case when $me = '$a' then '$b'::uuid else '$a'::uuid end)"
  together "public.lock_in('$game', 1, 1)"
  ok "$(db -c "select phase || ' ' || vote_number || ' ' || vote_attempt from public.games where id = '$game'") $(db -c "select count(*) from public.game_players where game_id = '$game' and voted_out_in = 1")" "voting 2 1 1" "round $round: 14 lock-ins at once, counted exactly once"
  c=$(db -c "select member_id from public.game_players where game_id = '$game' order by member_id offset 2 limit 1")
  together "public.pick('$game', 2, 1, case when $me = '$b' then '$c'::uuid else '$b'::uuid end)"
  together "public.lock_in('$game', 2, 1)"
  ok "$(db -c "select phase || ' ' || (revealed_word is not null) || ' ' || cardinality(revealed_imposters) from public.games where id = '$game'")" "finished true 2" "round $round: the second vote ends the game"
done

db -c "update public.games set phase = 'abandoned' where phase not in ('finished', 'abandoned')"
for round in 7 8 9; do
  game=$(db -c "select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-000000000001', false) is null; select public.deal('$room') ->> 'game_id'" | tail -1)
  : > "$WORK/taps"
  if [ "$round" = 9 ]; then
    together "case PHONE % 3 when 0 then public.word_said('$game') when 1 then public.open_vote('$game') else public.veto_word('$game') end"
    ok "$(grep -c '"status": "ok"' "$WORK/taps") $(db -c "select (vetoed_by is not null)::int + (ended_by is not null)::int + (phase = 'voting')::int from public.games where id = '$game'")" "1 1" "round $round: Veto, Word said and Open the vote at once, only the first counts"
  else
    together "public.veto_word('$game')"
    ok "$(grep -c '"next"' "$WORK/taps") $(db -c "select count(*) filter (where vetoed_by is not null and id = '$game') || ' ' || count(*) filter (where phase = 'clues') from public.games")" "1 1 1" "round $round: everyone vetoes at once, one new game is dealt"
    db -c "update public.games set phase = 'abandoned' where phase = 'clues'"
  fi
done
if grep -q ERROR "$WORK/taps"; then echo "FAIL: errors"; grep ERROR "$WORK/taps" | sort | uniq -c; fails=1; fi
exit $fails
