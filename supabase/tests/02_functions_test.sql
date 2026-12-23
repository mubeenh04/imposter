-- Plays whole games as simulated phones, then undoes everything.
\set ON_ERROR_STOP on
\pset tuples_only on
\pset format unaligned
set client_min_messages = notice;
begin;

create schema t;
create table t.results (ok boolean, what text);
create table t.v (k text primary key, id uuid);   -- ids to remember

create function t.phone(n int) returns uuid language sql immutable
  as $$ select ('a0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function t.ok(p boolean, what text) returns void language plpgsql as $$
begin
  insert into t.results values (coalesce(p, false), what);
  if p is not true then raise notice 'FAIL: %', what; end if;
end $$;
-- Runs one call as a phone, the way the API does. Phone 0 is signed out.
create function t.as(n int, q text) returns jsonb language plpgsql as $$
declare r jsonb; was text := current_user;
begin
  perform set_config('request.jwt.claims', case when n = 0 then '' else json_build_object('sub', t.phone(n), 'role', 'authenticated')::text end, true);
  perform set_config('request.jwt.claim.sub', case when n = 0 then '' else t.phone(n)::text end, true);
  perform set_config('role', case when n = 0 then 'anon' else 'authenticated' end, true);
  begin
    execute 'select ' || q into r;
  exception when others then
    r := jsonb_build_object('error', sqlerrm, 'code', sqlstate);
  end;
  perform set_config('role', was, true);
  return r;
end $$;
create function t.id(p text) returns uuid language sql stable as $$ select id from t.v where k = p $$;
create function t.keep(p text, i uuid) returns void language sql as $$ insert into t.v values (p, i) on conflict (k) do update set id = excluded.id $$;
create function t.g() returns public.games language sql volatile as $$ select g from public.games g where g.id = (select id from t.v where k = 'game') $$;
-- Phone n's member id in the test room
create function t.m(n int) returns uuid language sql volatile as $$ select id from public.room_members where room_id = (select id from t.v where k = 'room') and user_id = t.phone(n) $$;
create function t.deal(n int) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  r := t.as(n, format('public.deal(%L)', t.id('room')));
  if r ->> 'status' = 'ok' then perform t.keep('game', (r ->> 'game_id')::uuid); end if;
  return r;
end $$;
create function t.open() returns void language sql as $$ select t.as(1, format('public.open_vote(%L)', t.id('game'))) $$;
create function t.pick(n int, target uuid) returns jsonb language sql volatile as $$
  select t.as(n, format('public.pick(%L, %s, %s, %L)', (t.g()).id, (t.g()).vote_number, (t.g()).vote_attempt, target)) $$;
create function t.lock(n int) returns jsonb language sql volatile as $$
  select t.as(n, format('public.lock_in(%L, %s, %s)', (t.g()).id, (t.g()).vote_number, (t.g()).vote_attempt)) $$;
create function t.away(n int, who int) returns jsonb language sql volatile as $$
  select t.as(n, format('public.mark_away(%L, %s, %s, %L)', (t.g()).id, (t.g()).vote_number, (t.g()).vote_attempt, t.m(who))) $$;
-- Everyone in the game votes for one person (who votes for someone else), then locks in.
create function t.all_vote(target uuid) returns void language plpgsql as $$
declare p record; v_vote int := (t.g()).vote_number; v_try int := (t.g()).vote_attempt; v_id uuid := (t.g()).id; other uuid;
begin
  for p in select m.id, right(m.user_id::text, 12)::int as n from public.game_players gp join public.room_members m on m.id = gp.member_id where gp.game_id = v_id order by n loop
    select gp.member_id into other from public.game_players gp
      where gp.game_id = v_id and gp.member_id not in (target, p.id) and gp.voted_out_in is null
        and ((t.g()).vote_candidates is null or gp.member_id = any ((t.g()).vote_candidates)) limit 1;
    perform t.as(p.n, format('public.pick(%L, %s, %s, %L)', v_id, v_vote, v_try, case when p.id = target then other else target end));
    perform t.as(p.n, format('public.lock_in(%L, %s, %s)', v_id, v_vote, v_try));
  end loop;
end $$;
create function t.imps() returns uuid[] language sql volatile as $$ select imposter_ids from public.game_secrets where game_id = t.id('game') $$;
create function t.phone_of(m uuid) returns int language sql volatile as $$ select right(user_id::text, 12)::int from public.room_members where id = m $$;
-- Phone numbers in the current game, imposters or crew
create function t.crew() returns int[] language sql volatile as $$
  select array_agg(t.phone_of(member_id) order by t.phone_of(member_id)) from public.game_players where game_id = t.id('game') and member_id <> all (t.imps()) $$;

insert into auth.users (id, is_anonymous) select t.phone(n), true from generate_series(1, 40) n;

-- ================================================================ rooms and people
do $$
declare r jsonb; n int; x uuid;
begin
  r := t.as(1, $q$public.create_room('  Friday   lot ', 'Friday Lot 🎲', ' Alex ')$q$);
  perform t.keep('room', (r ->> 'room_id')::uuid);
  perform t.ok(r ->> 'status' = 'ok' and r ->> 'code' = 'fridaylot', 'a group chat name becomes the code');
  perform t.ok((select name = 'Friday lot' from public.rooms where id = t.id('room')), 'the room name is tidied');
  perform t.ok((select in_lobby and display_name = 'Alex' from public.room_members where id = t.m(1)), 'the room starter goes straight into the lobby');
  perform t.ok((select count(*) = 9 from public.room_lists where room_id = t.id('room')), 'a new room has 8 shared lists and its own ticked');
  perform t.ok((select count(*) = 1 from public.word_lists where room_id = t.id('room')), 'a new room has one inside-joke list');
  perform t.ok(t.as(2, $q$public.create_room('Copycat', 'FRÍDAY-LOT', 'Bo')$q$) ->> 'status' = 'taken', 'the same code spelled differently is taken');
  perform t.ok((select count(*) = 1 from public.rooms), 'a taken code leaves nothing behind');
  perform t.ok(t.as(2, $q$public.create_room('Tiny', 'a🎲b', 'Bo')$q$) ->> 'error' like 'A room code needs%', 'a code needs 3 letters or numbers');
  perform t.ok(t.as(2, $q$public.create_room('  ', 'okaycode', 'Bo')$q$) ->> 'error' like 'The room name%', 'a room needs a name');
  perform t.ok(t.as(2, $q$public.create_room('Fine', 'okaycode', null)$q$) ->> 'error' like 'Your name%', 'the room starter needs a name');
  r := t.as(30, $q$public.create_room('Uni flat', 'uniflat', 'Zee')$q$);
  perform t.keep('other', (r ->> 'room_id')::uuid);

  r := t.as(2, $q$public.open_room('  friday LOT ')$q$);
  perform t.ok(r ->> 'name' = 'Friday lot' and r -> 'me' = 'null' and r #>> '{names,0,name}' = 'Alex' and (r #>> '{names,0,in_use}')::boolean, 'open_room shows the names, and who is in use');
  perform t.ok(t.as(2, $q$public.open_room('nosuchroom')$q$) ->> 'status' = 'not_found', 'a wrong code says not found');
  perform t.ok(t.as(1, $q$public.open_room('fridaylot')$q$) ->> 'me' = t.m(1)::text, 'open_room knows which name this phone has');
  perform t.ok(t.deal(1) ->> 'status' = 'not_enough_players', 'one player is not enough to deal');

  for n in 2..8 loop
    perform t.as(n, format('public.add_me(%L, %L)', t.id('room'), 'P' || n));
  end loop;
  perform t.ok((select count(*) = 8 from public.room_members where room_id = t.id('room') and in_lobby), 'eight people join the lobby');
  perform t.ok(t.as(9, format('public.add_me(%L, %L)', t.id('room'), ' aLEX ')) ->> 'status' = 'taken', 'a name can only be used once in a room');
  perform t.ok(t.as(2, format('public.rename_me(%L, %L)', t.id('room'), 'alex')) ->> 'status' = 'taken', 'you cannot rename yourself to a used name');
  r := t.as(2, format('public.rename_me(%L, %L)', t.id('room'), 'Sam'));
  perform t.ok(r ->> 'status' = 'ok' and (select display_name = 'Sam' from public.room_members where id = t.m(2)), 'you can rename yourself');
  perform t.ok(t.as(2, format('public.rename_me(%L, %L)', t.id('room'), 'SAM')) ->> 'status' = 'ok', 'you can change the capitals in your own name');
  perform t.ok(t.as(2, format('public.rename_me(%L, %L)', t.id('room'), repeat('x', 31))) ->> 'error' like '%30 characters%', 'names stop at 30 characters');

  -- phone 9 is Sam's new phone
  x := t.m(2);
  perform t.ok(t.as(9, format('public.claim_name(%L)', x)) ->> 'status' = 'ok' and t.m(9) = x and t.m(2) is null, 'a new phone takes the name over from the old one');
  perform t.as(2, format('public.claim_name(%L)', x));
  perform t.as(9, format('public.add_me(%L, %L)', t.id('room'), 'Mike'));
  perform t.keep('mike', t.m(9));
  r := t.as(9, format('public.add_me(%L, %L)', t.id('room'), 'Mikey'));
  perform t.ok(r ->> 'status' = 'ok'
    and (select user_id is null and not in_lobby from public.room_members where id = t.id('mike')), 'a phone holds one name per room, and the old one is freed');
  perform t.ok(jsonb_array_length(t.as(1, 'public.my_rooms()')) = 1 and t.as(1, 'public.my_rooms()') #>> '{0,my_name}' = 'Alex', 'my_rooms lists the rooms this phone joined');
  perform t.ok(t.as(39, 'public.my_rooms()') = '[]', 'a new phone has no rooms');

  perform t.as(9, format('public.leave_lobby(%L)', t.id('room')));
  perform t.ok((select not in_lobby from public.room_members where id = t.m(9)), 'you can leave the lobby');
  perform t.as(9, format('public.join_lobby(%L)', t.id('room')));
  perform t.ok((select in_lobby from public.room_members where id = t.m(9)), 'and come back');
  perform t.as(3, format('public.remove_from_lobby(%L)', t.m(9)));
  perform t.ok((select not in_lobby and user_id is not null from public.room_members where id = t.m(9)), 'anyone can take someone out, and they keep their name');
  perform t.ok(t.as(9, format('public.claim_name(%L)', gen_random_uuid())) ->> 'status' = 'gone', 'a removed name says so');
end $$;

-- ================================================================ strangers and signed-out phones
do $$
declare q text; f record;
begin
  foreach q in array array[
    format('public.deal(%L)', t.id('room')), format('public.join_lobby(%L)', t.id('room')), format('public.leave_lobby(%L)', t.id('room')),
    format('public.rename_me(%L, %L)', t.id('room'), 'Spy'), format('public.remove_from_lobby(%L)', t.m(1)),
    format('public.become_game_master(%L)', t.id('room')), format('public.stop_game_master(%L)', t.id('room')),
    format('public.set_room_lists(%L, %L)', t.id('room'), '{}'), format('public.set_steal(%L, true)', t.id('room')),
    format('public.list_counts(%L)', t.id('room')), format('public.recycle_words(%L)', t.id('room')),
    format('public.add_word(%L, (select id from public.word_lists where name = %L), %L)', t.id('room'), 'Music', 'Spy') ]
  loop
    perform t.ok(t.as(30, q) ->> 'code' = '42501', 'another group cannot call ' || split_part(q, '(', 1));
  end loop;
  -- every game function is closed to signed-out visitors, and every helper to phones
  for f in select p.oid, p.oid::regprocedure::text as sig from pg_proc p where p.pronamespace = 'public'::regnamespace loop
    perform t.ok(not has_function_privilege('anon', f.oid, 'execute') and has_function_privilege('authenticated', f.oid, 'execute'), 'signed-in phones only: ' || f.sig);
    perform t.ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = f.oid), 'runs with a fixed search path: ' || f.sig);
  end loop;
  perform t.ok((select count(*) = 4 and bool_and(p.proname in ('normalize_word', 'is_admin', 'is_room_member', 'can_see_game'))
    from pg_proc p where p.pronamespace = 'private'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')), 'phones cannot call the private helpers');
  perform t.ok(t.as(0, 'public.my_rooms()') ->> 'code' = '42501', 'a signed-out visitor gets nothing');
end $$;

-- ================================================================ words
do $$
declare r jsonb; own uuid := (select id from public.word_lists where room_id = t.id('room')); music uuid := (select id from public.word_lists where name = 'Music');
begin
  perform t.ok(t.deal(1) ->> 'status' = 'out_of_words' and (t.deal(1) ->> 'played')::int = 0, 'dealing with empty lists says so');
  perform t.ok(t.as(1, format('public.add_word(%L, %L, %L)', t.id('room'), music, ' Taylor  Swift ')) ->> 'status' = 'added', 'anyone can add to a shared list');
  perform t.ok((select text = 'Taylor Swift' and added_by = t.m(1) from public.words), 'the word is tidied and remembers who added it');
  r := t.as(2, format('public.add_word(%L, %L, %L)', t.id('room'), own, 'taylor-SWIFT'));
  perform t.ok(r ->> 'status' = 'duplicate' and r ->> 'list' = 'Music', 'a duplicate is refused and names the list it is in');
  perform t.ok(t.as(2, format('public.add_word(%L, %L, %L)', t.id('room'), own, ' !!! ')) ->> 'status' = 'empty', 'a word needs a letter or number');
  perform t.ok(t.as(2, format('public.add_word(%L, %L, %L)', t.id('room'), own, repeat('x', 61))) ->> 'error' like '%60 characters%', 'words stop at 60 characters');
  perform t.ok(t.as(2, format('public.add_word(%L, %L, %L)', t.id('room'), own, 'The braai incident')) ->> 'status' = 'added', 'anyone can add an inside joke');
  perform t.ok(t.as(30, format('public.add_word(%L, %L, %L)', t.id('other'), own, 'Hello')) ->> 'code' = '42501', 'another group cannot add to your inside jokes');
  perform t.ok(t.as(30, format('public.add_word(%L, (select id from public.word_lists where room_id = %L), %L)', t.id('other'), t.id('other'), 'The braai incident')) ->> 'status' = 'added', 'and does not learn that you already have a word');
  perform t.ok(t.as(1, format('public.set_room_lists(%L, array[%L]::uuid[])', t.id('room'), (select id from public.word_lists where room_id = t.id('other')))) ? 'error', 'a room cannot tick another group''s list');
  r := t.as(1, format('public.list_counts(%L)', t.id('room')));
  perform t.ok((r ->> 'left')::int = 2 and jsonb_array_length(r -> 'lists') = 9 and (r #>> '{lists,0,own}')::boolean, 'list counts add up, own list first');
  perform t.as(1, format('public.set_room_lists(%L, array[%L]::uuid[])', t.id('room'), own));
  r := t.as(1, format('public.list_counts(%L)', t.id('room')));
  perform t.ok((r ->> 'left')::int = 1 and (select count(*) = 1 from public.room_lists where room_id = t.id('room')), 'unticking lists changes what is left');
  perform t.as(1, format('public.set_room_lists(%L, array(select id from public.word_lists where room_id is null or room_id = %L))', t.id('room'), t.id('room')));
  perform t.as(1, format('public.set_room_lists(%L, array(select id from public.word_lists))', t.id('room')));
  -- 200 more words so the rest of the games never run out
  insert into public.words (list_id, text) select music, 'Song ' || i from generate_series(1, 200) i;
end $$;

-- ================================================================ a normal game, 8 players
do $$
declare r jsonb; before jsonb; g public.games; cards jsonb; n int; imp int; w text; crew int[]; a uuid; b uuid;
begin
  before := t.as(1, format('public.list_counts(%L)', t.id('room')));
  r := t.deal(1);
  perform t.ok(r ->> 'status' = 'ok', 'eight players can deal');
  g := t.g();
  perform t.ok(g.phase = 'clues' and g.imposter_count = 1 and g.mode = 'normal' and not g.steal_enabled, 'the game starts on the clue laps with 1 imposter');
  perform t.ok((select count(*) = 8 from public.game_players where game_id = g.id) and exists (select 1 from public.game_players where game_id = g.id and member_id = g.starter_id), 'everyone in the lobby is dealt in, and a player starts');
  r := t.deal(2);
  perform t.ok(r ->> 'status' = 'game_running' and r ->> 'game_id' = g.id::text, 'a second Deal joins the running game');

  select jsonb_agg(t.as(i, format('public.my_card(%L)', g.id))) into cards from generate_series(1, 8) i;
  select secret_text into w from public.game_secrets where game_id = g.id;
  perform t.ok((select count(*) = 1 from jsonb_array_elements(cards) c where c = '{"role": "imposter"}'), 'one phone gets the imposter card, with nothing else on it');
  perform t.ok((select count(*) = 7 from jsonb_array_elements(cards) c where c = jsonb_build_object('role', 'crew', 'word', w)), 'the other seven get the same word');
  imp := t.phone_of((t.imps())[1]); crew := t.crew();
  perform t.ok(t.as(imp, format('public.my_card(%L)', g.id)) ->> 'role' = 'imposter', 'the imposter card goes to the imposter');
  perform t.ok(t.as(imp, format('public.my_card(%L, true)', g.id)) = '{"role": "imposter"}' and not (t.as(crew[1], format('public.my_card(%L, true)', g.id)) ? 'imposters'), 'only a game master can ask for the imposters');
  perform t.ok(t.as(9, format('public.my_card(%L)', g.id)) = '{"role": "not_playing"}', 'someone not dealt in gets no card');
  perform t.ok(t.as(30, format('public.my_card(%L)', g.id)) ->> 'code' = '42501', 'another group cannot ask for a card');
  perform t.ok(g.revealed_word is null and g.revealed_imposters is null, 'nothing is revealed in the game itself');
  perform t.ok(t.as(1, format('public.list_counts(%L)', t.id('room'))) = before, 'list counts do not move during a game, so they cannot hint at the category');
  perform t.ok(t.as(imp, format('public.claim_name(%L)', t.m(crew[1]))) ->> 'status' = 'game_running' and t.m(imp) is not null, 'a player cannot hop onto a friend''s name to see their card');
  perform t.ok(t.as(imp, format('public.add_me(%L, %L)', t.id('room'), 'Nobody')) ->> 'status' = 'game_running', 'or drop their name mid-game');
  perform t.ok(t.as(1, format('public.become_game_master(%L)', t.id('room'))) ->> 'status' = 'game_running', 'game master only changes between games');
  perform t.ok(t.as(1, format('public.pick(%L, 1, 1, %L)', g.id, t.m(2))) ->> 'status' = 'moved_on', 'no voting before the vote opens');

  perform t.ok(t.as(9, format('public.open_vote(%L)', g.id)) ->> 'status' = 'ok' and (t.g()).phase = 'voting', 'anyone in the room can open the vote');
  perform t.ok(t.as(1, format('public.open_vote(%L)', g.id)) ->> 'status' = 'moved_on', 'opening it twice does nothing');
  perform t.ok(t.as(1, format('public.word_said(%L)', g.id)) ->> 'phase' = 'voting', 'the word only counts during the clue laps');
  perform t.ok(t.pick(1, t.m(1)) ->> 'error' like '%yourself%', 'no voting for yourself');
  perform t.ok(t.pick(9, t.m(1)) ->> 'code' = '42501', 'only players vote');
  perform t.ok(t.pick(1, t.m(9)) ? 'error', 'only players can be picked');
  perform t.ok(t.lock(1) ->> 'status' = 'no_pick', 'you need a pick to lock in');
  perform t.pick(1, t.m(2)); perform t.pick(1, t.m(3));
  perform t.ok((select count(*) = 1 and min(target_id::text) = t.m(3)::text from public.votes where game_id = g.id), 'you can change your pick');
  perform t.pick(1, null);
  perform t.ok((select count(*) = 0 from public.votes where game_id = g.id), 'you can take your pick back');

  -- a 4-4 tie between a and b
  a := t.m(1); b := t.m(2);
  perform t.pick(1, b); perform t.pick(2, a);
  for n in 3..5 loop perform t.pick(n, a); end loop;
  for n in 6..8 loop perform t.pick(n, b); end loop;
  for n in 1..7 loop perform t.lock(n); end loop;
  perform t.ok(t.pick(1, t.m(4)) ->> 'status' = 'locked', 'a locked vote cannot change');
  perform t.ok((t.g()).vote_attempt = 1, 'the vote waits for the last person');
  perform t.lock(8);
  g := t.g();
  perform t.ok(g.phase = 'voting' and g.vote_number = 1 and g.vote_attempt = 2 and g.vote_candidates @> array[a, b] and cardinality(g.vote_candidates) = 2, 'a tie means a revote between the tied two');
  perform t.ok(t.as(3, format('public.pick(%L, 1, 1, %L)', g.id, a)) ->> 'status' = 'moved_on' and t.as(3, format('public.lock_in(%L, 1, 1)', g.id)) ->> 'status' = 'moved_on', 'a late tap does not count in the next vote');
  perform t.ok(t.as(3, format('public.mark_away(%L, 1, 1, %L)', g.id, t.m(4))) ->> 'status' = 'moved_on', 'nor does a late mark-away');
  perform t.ok(t.pick(3, t.m(4)) ? 'error', 'only the tied players can be picked');

  -- ties again, then breaks
  perform t.pick(1, b); perform t.pick(2, a);
  for n in 3..5 loop perform t.pick(n, a); end loop;
  for n in 6..8 loop perform t.pick(n, b); end loop;
  for n in 1..8 loop perform t.lock(n); end loop;
  perform t.ok((t.g()).vote_attempt = 3, 'a second tie means another revote');
  perform t.pick(1, b); for n in 2..8 loop perform t.pick(n, a); end loop;
  for n in 1..8 loop perform t.lock(n); end loop;
  g := t.g();
  perform t.ok(g.phase = 'finished' and g.ended_by = 'vote' and g.revealed_word = w and g.revealed_imposters = t.imps() and g.finished_at is not null, 'the last lock-in ends the game and reveals the answers');
  perform t.ok((select array_agg(member_id) = array[a] from public.game_players where game_id = g.id and voted_out_in = 1), 'most votes is out');
  perform t.ok((t.as(1, format('public.list_counts(%L)', t.id('room'))) ->> 'left')::int = (before ->> 'left')::int - 1, 'the word is scratched off once the game is over');
  perform t.ok((t.as(30, format('public.list_counts(%L)', t.id('other'))) ->> 'played')::int = 0, 'but not for another group');
end $$;

-- ================================================================ word said, away, abandon
do $$
declare g public.games; n int;
begin
  perform t.deal(1);
  perform t.ok(t.as(4, format('public.word_said(%L)', t.id('game'))) ->> 'status' = 'ok', 'anyone can tap Word said');
  g := t.g();
  perform t.ok(g.phase = 'finished' and g.ended_by = 'word_said' and g.revealed_imposters is not null and g.revealed_word is not null, 'word said ends the game at once');
  perform t.ok(t.as(5, format('public.word_said(%L)', t.id('game'))) ->> 'status' = 'moved_on', 'tapping it twice does nothing');

  perform t.deal(1); perform t.open();
  for n in 1..6 loop perform t.pick(n, t.m(7)); perform t.lock(n); end loop;
  perform t.pick(7, t.m(1));
  perform t.ok(t.away(1, 2) ->> 'status' = 'locked', 'someone who has voted cannot be marked away');
  perform t.away(1, 7);
  perform t.ok((select target_id is null and locked_at is not null from public.votes where game_id = t.id('game') and voter_id = t.m(7)), 'a missing player can be marked away');
  perform t.pick(7, t.m(2));
  perform t.ok((select target_id = t.m(2) and locked_at is null from public.votes where game_id = t.id('game') and voter_id = t.m(7)), 'and picking undoes it if they are back');
  perform t.away(1, 7); perform t.away(1, 8);
  perform t.ok((t.g()).phase = 'finished' and (select voted_out_in = 1 from public.game_players where game_id = t.id('game') and member_id = t.m(7)), 'the vote finishes without them');

  perform t.deal(1); perform t.open();
  for n in 1..8 loop perform t.away(1, n); end loop;
  perform t.ok((t.g()).phase = 'voting' and (t.g()).vote_attempt = 2 and (t.g()).vote_candidates is null, 'if everyone is marked away, the vote starts again');
  perform t.ok(t.as(9, format('public.abandon_game(%L)', t.id('game'))) ->> 'status' = 'ok' and (t.g()).phase = 'abandoned' and (t.g()).revealed_word is null, 'a stuck game can be dropped, with no result');
  perform t.ok(t.deal(2) ->> 'status' = 'ok', 'and a new one dealt');
  perform t.as(1, format('public.abandon_game(%L)', t.id('game')));
end $$;

-- ================================================================ the steal, 1 imposter
do $$
declare g public.games; imp uuid; ip int; crew int[];
begin
  perform t.as(3, format('public.set_steal(%L, true)', t.id('room')));
  perform t.deal(1); perform t.open(); imp := (t.imps())[1]; ip := t.phone_of(imp); crew := t.crew();
  perform t.all_vote(imp);
  g := t.g();
  perform t.ok(g.phase = 'steal' and g.revealed_imposters = array[imp] and g.revealed_word is null and g.finished_at is null, 'a caught imposter gets a guess, with the word still hidden');
  perform t.ok(t.as(ip, format('public.my_card(%L)', g.id)) = '{"role": "imposter"}', 'and their card still does not show it');
  perform t.ok(t.as(ip, format('public.judge_steal(%L, %L, true)', g.id, imp)) ->> 'code' = '42501', 'an imposter cannot judge their own guess');
  perform t.ok(t.as(9, format('public.judge_steal(%L, %L, true)', g.id, imp)) ->> 'code' = '42501', 'nor can someone who is not playing');
  perform t.ok(t.as(crew[1], format('public.judge_steal(%L, %L, true)', g.id, t.m(crew[2]))) ->> 'status' = 'moved_on', 'only a caught imposter''s guess can be judged');
  perform t.as(crew[1], format('public.judge_steal(%L, %L, true)', g.id, imp));
  perform t.ok((t.g()).phase = 'finished' and (t.g()).revealed_word is not null and (select steal_result = 'right' from public.game_players where game_id = g.id and member_id = imp), 'a right guess ends the game');
  perform t.ok(t.as(crew[2], format('public.judge_steal(%L, %L, false)', g.id, imp)) ->> 'status' = 'moved_on', 'a second call on the same guess does nothing');
  perform t.ok(t.as(ip, format('public.undo_steal(%L, %L)', g.id, imp)) ->> 'code' = '42501', 'an imposter cannot undo it');
  perform t.as(crew[2], format('public.undo_steal(%L, %L)', g.id, imp));
  perform t.ok((t.g()).phase = 'steal' and (t.g()).revealed_word is null, 'a wrong tap can be undone');
  perform t.as(crew[2], format('public.judge_steal(%L, %L, false)', g.id, imp));
  perform t.ok((t.g()).phase = 'finished' and (select steal_result = 'wrong' from public.game_players where game_id = g.id and member_id = imp), 'and judged again');

  -- steal on, but the wrong person was voted out
  perform t.deal(1); perform t.open(); crew := t.crew();
  perform t.all_vote(t.m(crew[1]));
  perform t.ok((t.g()).phase = 'finished' and (t.g()).revealed_word is not null, 'no steal when no imposter was caught');
  perform t.ok(t.as(crew[2], format('public.undo_steal(%L, %L)', g.id, imp)) ->> 'status' = 'moved_on', 'an older game cannot be reopened');
end $$;

-- ================================================================ 11, 12 and 14 players, two imposters
do $$
declare n int; g public.games; imps uuid[]; crew int[];
begin
  perform t.as(9, format('public.join_lobby(%L)', t.id('room')));
  for n in 10..11 loop perform t.as(n, format('public.add_me(%L, %L)', t.id('room'), 'P' || n)); end loop;
  perform t.deal(1);
  perform t.ok((t.g()).imposter_count = 1 and cardinality(t.imps()) = 1, '11 players: 1 imposter');
  perform t.as(1, format('public.abandon_game(%L)', t.id('game')));
  perform t.as(12, format('public.add_me(%L, %L)', t.id('room'), 'P12'));
  perform t.deal(1); imps := t.imps(); crew := t.crew();
  perform t.ok((t.g()).imposter_count = 2 and cardinality(imps) = 2 and imps[1] <> imps[2], '12 players: 2 different imposters');
  perform t.ok((select count(*) = 2 from generate_series(1, 12) i where t.as(i, format('public.my_card(%L)', t.id('game'))) = '{"role": "imposter"}'), 'neither imposter''s card mentions the other');

  -- both caught; first guess wrong, second right
  perform t.open(); perform t.all_vote(imps[1]);
  g := t.g();
  perform t.ok(g.phase = 'voting' and g.vote_number = 2 and g.vote_attempt = 1 and g.vote_candidates is null and g.revealed_imposters is null, 'the second vote follows, with no roles shown');
  perform t.ok(t.pick(crew[1], imps[1]) ? 'error', 'the first person out cannot be picked again');
  perform t.ok(t.pick(t.phone_of(imps[1]), t.m(crew[1])) ->> 'status' = 'ok', 'but they still vote');
  perform t.all_vote(imps[2]);
  perform t.ok((t.g()).phase = 'steal', 'both caught: on to the guesses');
  perform t.as(crew[1], format('public.judge_steal(%L, %L, false)', g.id, imps[1]));
  perform t.ok((t.g()).phase = 'steal' and (t.g()).revealed_word is null, 'after one wrong guess the other still gets theirs');
  perform t.as(crew[1], format('public.judge_steal(%L, %L, true)', g.id, imps[2]));
  perform t.ok((t.g()).phase = 'finished', 'then the game ends');

  -- one caught, first guess right ends it
  perform t.deal(1); perform t.open(); imps := t.imps(); crew := t.crew();
  perform t.all_vote(imps[1]); perform t.all_vote(t.m(crew[1]));
  perform t.ok((t.g()).phase = 'steal' and t.as(crew[2], format('public.judge_steal(%L, %L, true)', t.id('game'), imps[2])) ->> 'status' = 'moved_on', 'an imposter who got away has nothing to guess');
  perform t.as(crew[1], format('public.judge_steal(%L, %L, true)', t.id('game'), imps[1]));
  perform t.ok((t.g()).phase = 'finished', 'only the caught imposter is judged');

  -- steal off
  perform t.as(1, format('public.set_steal(%L, false)', t.id('room')));
  for n in 13..14 loop perform t.as(n, format('public.add_me(%L, %L)', t.id('room'), 'P' || n)); end loop;
  perform t.deal(1); perform t.open(); imps := t.imps();
  perform t.as(1, format('public.set_steal(%L, true)', t.id('room')));
  perform t.ok((t.g()).imposter_count = 2 and (select count(*) = 14 from public.game_players where game_id = t.id('game')), '14 players: 2 imposters');
  perform t.all_vote(imps[1]); perform t.all_vote(imps[2]);
  perform t.ok((t.g()).phase = 'finished' and (select count(*) = 2 from public.game_players where game_id = t.id('game') and voted_out_in is not null), 'switching the steal on mid-game does not change the game being played');
  perform t.as(1, format('public.set_steal(%L, false)', t.id('room')));
end $$;

-- ================================================================ game master mode
do $$
declare r jsonb; before jsonb; g public.games; n int; own uuid := (select id from public.word_lists where room_id = t.id('room'));
begin
  for n in 13..14 loop perform t.as(1, format('public.remove_from_lobby(%L)', t.m(n))); end loop;
  perform t.ok(t.as(1, format('public.become_game_master(%L)', t.id('room'))) ->> 'status' = 'ok', 'someone can volunteer as game master');
  perform t.ok(t.as(2, format('public.become_game_master(%L)', t.id('room'))) ->> 'status' = 'taken', 'one game master at a time');
  before := t.as(2, format('public.list_counts(%L)', t.id('room')));
  perform t.deal(2); g := t.g();
  perform t.ok(g.phase = 'awaiting_word' and g.mode = 'game_master' and g.game_master_id = t.m(1), 'the game waits for the game master''s word');
  perform t.ok(g.imposter_count = 1 and (select count(*) = 11 and count(*) filter (where member_id = t.m(1)) = 0 from public.game_players where game_id = g.id), 'the game master does not count towards the 12');
  perform t.ok((select bool_and(t.as(i, format('public.my_card(%L)', g.id)) = '{"role": "waiting"}') from generate_series(2, 12) i), 'every card says wait until the word is in');
  perform t.ok(t.as(2, format('public.set_secret(%L, %L)', g.id, 'Hacked')) ->> 'code' = '42501' and t.as(2, format('public.check_secret(%L, %L)', g.id, 'Hacked')) ->> 'code' = '42501', 'only the game master can type it');
  perform t.ok(t.as(1, format('public.open_vote(%L)', g.id)) ->> 'status' = 'moved_on', 'no vote before there is a word');
  perform t.ok(t.as(1, format('public.check_secret(%L, %L)', g.id, 'song 7')) ->> 'list' = 'Music', 'the game master is told when a word is on a list');
  perform t.ok(t.as(1, format('public.check_secret(%L, %L)', g.id, 'Leo''s Tent')) ->> 'status' = 'new', 'or new');
  perform t.ok(t.as(1, format('public.check_secret(%L, %L)', g.id, ' ?')) ->> 'status' = 'empty' and t.as(1, format('public.set_secret(%L, %L)', g.id, ' ?')) ->> 'status' = 'empty', 'an empty secret is refused');
  r := t.as(1, format('public.set_secret(%L, %L)', g.id, ' Leo''s  Tent '));
  perform t.ok(r ->> 'status' = 'ok' and r -> 'list' = 'null' and (t.g()).phase = 'clues', 'a new word starts the game');
  perform t.ok((select count(*) = 1 from public.words w join public.played_words p on p.word_id = w.id where w.list_id = own and w.text = 'Leo''s Tent' and p.room_id = t.id('room') and w.added_by = t.m(1)), 'and goes on the room''s own list, already played');
  perform t.ok(t.as(2, format('public.list_counts(%L)', t.id('room'))) = before, 'and the list counts still give nothing away');
  r := t.as(1, format('public.my_card(%L)', g.id));
  perform t.ok(r ->> 'role' = 'game_master' and r ->> 'word' = 'Leo''s Tent' and not r ? 'imposters', 'the game master sees only the word');
  perform t.ok(t.as(1, format('public.set_secret(%L, %L)', g.id, 'Second try')) ->> 'status' = 'moved_on', 'the word cannot change after the deal');
  perform t.open();
  perform t.ok(t.pick(2, t.m(1)) ->> 'error' like 'You can''t vote for that person%', 'nobody can vote for the game master');
  perform t.ok(t.pick(1, t.m(1)) ? 'error', 'not even the game master');
  perform t.ok(t.pick(13, t.m(2)) ->> 'code' = '42501' and t.away(2, 13) ? 'error', 'someone not in the game cannot vote');
  perform t.ok(t.as(1, format('public.stop_game_master(%L)', t.id('room'))) ->> 'status' = 'game_running', 'and stays until the game is over');
  perform t.all_vote((t.imps())[1]);
  perform t.ok((t.g()).phase = 'voting', 'the vote waits for the game master');
  perform t.ok(t.pick(1, (t.imps())[1]) ->> 'status' = 'ok' and t.lock(1) ->> 'status' = 'ok', 'the game master votes');
  perform t.ok((t.g()).phase = 'finished' and (t.g()).revealed_word = 'Leo''s Tent', 'then the game runs like any other');
  perform t.ok((select count(*) = 12 from public.votes where game_id = g.id and locked_at is not null), 'and their vote is on the record');
  perform t.ok(not (t.g()).game_master_saw, 'seeing only the word costs nothing');

  -- the game master's vote can decide it
  perform t.deal(1); perform t.as(1, format('public.set_secret(%L, %L)', t.id('game'), 'Second tent')); perform t.open(); g := t.g();
  for n in 2..12 loop
    if n < 8 then perform t.pick(n, t.m(case when n = 2 then 9 else 2 end)); else perform t.pick(n, t.m(case when n = 9 then 2 else 9 end)); end if;
    perform t.lock(n);
  end loop;
  perform t.ok((select count(*) filter (where target_id = t.m(2)) = 6 and count(*) filter (where target_id = t.m(9)) = 5 from public.votes where game_id = g.id), 'six votes to five');
  perform t.pick(1, t.m(9)); perform t.lock(1);
  perform t.ok((t.g()).vote_attempt = 2 and (t.g()).vote_candidates @> array[t.m(2), t.m(9)], 'the game master''s vote makes it a tie');
  perform t.all_vote(t.m(9));
  perform t.ok((t.g()).phase = 'voting' and t.away(2, 1) ->> 'status' = 'ok' and (t.g()).phase = 'finished', 'a game master who left can be marked away');

  -- looking at the imposters costs them their vote
  perform t.deal(1); perform t.as(1, format('public.set_secret(%L, %L)', t.id('game'), 'Third tent')); g := t.g();
  perform t.ok(t.as(1, format('public.my_card(%L, true)', g.id)) -> 'imposters' = to_jsonb(t.imps()), 'the game master sees the imposters if they ask');
  perform t.ok((t.g()).game_master_saw, 'and that is noted');
  perform t.open();
  perform t.ok(t.pick(1, t.m(2)) ->> 'code' = '42501' and t.away(2, 1) ? 'error', 'so they get no vote');
  perform t.all_vote((t.imps())[1]);
  perform t.ok((t.g()).phase = 'finished', 'and nobody waits for them');

  -- looking halfway through the vote
  perform t.deal(1); perform t.as(1, format('public.set_secret(%L, %L)', t.id('game'), 'Fourth tent')); perform t.open(); g := t.g();
  perform t.pick(1, t.m(2)); perform t.all_vote((t.imps())[1]);
  perform t.ok((t.g()).phase = 'voting', 'still waiting for the game master to lock in');
  r := t.as(1, format('public.my_card(%L, true)', g.id));
  perform t.ok(r ? 'imposters' and (t.g()).phase = 'finished' and not exists (select 1 from public.votes where game_id = g.id and voter_id = t.m(1)), 'looking drops their pick and lets the vote finish');
  perform t.as(1, format('public.my_card(%L, true)', g.id));

  -- looking after locking in
  perform t.deal(1); perform t.as(1, format('public.set_secret(%L, %L)', t.id('game'), 'Fifth tent')); perform t.open(); g := t.g();
  perform t.pick(1, t.m(2)); perform t.lock(1); perform t.as(1, format('public.my_card(%L, true)', g.id));
  perform t.ok((select locked_at is not null and target_id = t.m(2) from public.votes where game_id = g.id and voter_id = t.m(1)), 'a vote already locked in still counts');
  perform t.ok(t.as(2, format('public.my_card(%L, true)', g.id)) ->> 'role' in ('crew', 'imposter') and t.as(2, format('public.my_card(%L, true)', g.id)) - 'imposters' = t.as(2, format('public.my_card(%L, true)', g.id)), 'and players still cannot ask');
  perform t.all_vote((t.imps())[1]);
  perform t.ok((t.g()).phase = 'finished' or (t.g()).vote_attempt = 2, 'then it finishes as usual');
  perform t.as(1, format('public.abandon_game(%L)', g.id));
  delete from public.words where list_id = own and text in ('Second tent', 'Third tent', 'Fourth tent', 'Fifth tent');

  perform t.deal(1);
  perform t.ok(t.as(1, format('public.check_secret(%L, %L)', t.id('game'), 'leos tent')) ->> 'status' = 'played', 'a word played here before is pointed out');
  r := t.as(1, format('public.set_secret(%L, %L)', t.id('game'), 'TAYLOR swift'));
  perform t.ok(r ->> 'list' = 'Music' and t.as(1, format('public.my_card(%L)', t.id('game'))) ->> 'word' = 'Taylor Swift', 'a word from a list keeps the list''s spelling');
  perform t.ok((select count(*) = 1 from public.words where normalized = 'taylorswift'), 'and is not added twice');
  perform t.as(1, format('public.word_said(%L)', t.id('game')));
  perform t.as(13, format('public.join_lobby(%L)', t.id('room')));
  perform t.deal(1);
  perform t.ok((t.g()).imposter_count = 2, 'a game master plus 12 players: 2 imposters');
  perform t.as(1, format('public.abandon_game(%L)', t.id('game')));
  perform t.as(1, format('public.stop_game_master(%L)', t.id('room')));
  perform t.ok((select not is_game_master and in_lobby from public.room_members where id = t.m(1)), 'they can go back to playing');
  perform t.as(1, format('public.become_game_master(%L)', t.id('room')));
  perform t.as(1, format('public.leave_lobby(%L)', t.id('room')));
  perform t.ok((select not is_game_master from public.room_members where id = t.m(1)), 'leaving the lobby stops it too');
  perform t.as(1, format('public.join_lobby(%L)', t.id('room')));
end $$;

-- ================================================================ 12 quiet hours
do $$
declare r jsonb;
begin
  perform t.deal(1);
  update public.rooms set last_activity_at = now() - interval '11 hours 59 minutes' where id = t.id('room');
  perform private.clear_quiet_rooms();
  perform t.ok((select count(*) > 0 from public.room_members where room_id = t.id('room') and in_lobby) and (t.g()).phase = 'clues', 'just under 12 quiet hours changes nothing');
  update public.rooms set last_activity_at = now() - interval '12 hours 1 minute' where id = t.id('room');
  perform private.clear_quiet_rooms();
  perform t.ok((select count(*) = 0 from public.room_members where room_id = t.id('room') and in_lobby) and (t.g()).phase = 'abandoned', 'after 12 the lobby empties and the game is abandoned');
  perform t.ok((select count(*) >= 14 from public.room_members where room_id = t.id('room')) and (select count(*) > 0 from public.played_words where room_id = t.id('room')), 'names and history stay');
  perform t.ok((select in_lobby from public.room_members where room_id = t.id('other')), 'other rooms are left alone');

  -- the first tap after a quiet spell clears it too, even if the timer has not run yet
  perform t.as(1, format('public.join_lobby(%L)', t.id('room'))); perform t.as(2, format('public.join_lobby(%L)', t.id('room'))); perform t.as(3, format('public.join_lobby(%L)', t.id('room')));
  perform t.deal(1);
  update public.rooms set last_activity_at = now() - interval '13 hours' where id = t.id('room');
  perform t.as(4, format('public.join_lobby(%L)', t.id('room')));
  perform t.ok((select array_agg(id) = array[t.m(4)] from public.room_members where room_id = t.id('room') and in_lobby) and (t.g()).phase = 'abandoned', 'the first person back starts with an empty lobby');
  perform t.ok((select last_activity_at > now() - interval '1 minute' from public.rooms where id = t.id('room')), 'and the clock starts again');
  update public.rooms set last_activity_at = now() - interval '13 hours' where id = t.id('room');
  r := t.deal(4);
  perform t.ok(r = '{"status": "not_enough_players", "players": 0}' and (select count(*) = 0 from public.room_members where room_id = t.id('room') and in_lobby), 'Deal on a stale lobby empties it instead of dealing');
end $$;

-- ================================================================ running out of words
do $$
declare r jsonb; own uuid := (select id from public.word_lists where room_id = t.id('room')); n int;
begin
  for n in 1..4 loop perform t.as(n, format('public.join_lobby(%L)', t.id('room'))); end loop;
  perform t.as(1, format('public.set_room_lists(%L, array[%L]::uuid[])', t.id('room'), own));
  delete from public.played_words where room_id = t.id('room');
  perform t.deal(1); perform t.keep('g1', t.id('game')); perform t.as(1, format('public.word_said(%L)', t.id('game')));
  perform t.deal(1); perform t.as(1, format('public.word_said(%L)', t.id('game')));
  perform t.ok((select count(distinct word_id) = 2 from public.game_secrets where game_id in (t.id('g1'), t.id('game'))), 'a played word does not come up again');
  r := t.deal(1);
  perform t.ok(r ->> 'status' = 'out_of_words' and (r ->> 'played')::int = 2, 'when the ticked lists run out, it says so');
  perform t.as(1, format('public.recycle_words(%L)', t.id('room')));
  perform t.ok(t.deal(1) ->> 'status' = 'ok', 'putting the played words back lets you deal again');
  perform t.as(1, format('public.recycle_words(%L)', t.id('room')));
  perform t.ok((select count(*) = 1 from public.played_words where room_id = t.id('room')), 'the word being played now is never put back');
  perform t.as(1, format('public.abandon_game(%L)', t.id('game')));
end $$;

-- ================================================================ vetoing a word
create function t.veto(n int) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  r := t.as(n, format('public.veto_word(%L)', t.id('game')));
  if r #>> '{next,status}' = 'ok' then
    perform t.keep('vetoed', t.id('game'));
    perform t.keep('game', (r #>> '{next,game_id}')::uuid);
  end if;
  return r;
end $$;
do $$
declare
  r jsonb; g public.games; n int; crew int; films uuid := (select id from public.word_lists where name = 'Films' and room_id is null);
  room uuid := t.id('room'); before uuid; seen text; left_before int; left_after int; chi float; c text;
begin
  insert into public.words (list_id, text) select films, 'Veto ' || i from generate_series(1, 40) i;
  perform t.as(1, format('public.set_room_lists(%L, array[%L]::uuid[])', room, films));
  for n in 1..7 loop perform t.as(n, format('public.join_lobby(%L)', room)); end loop;
  perform t.as(8, format('public.leave_lobby(%L)', room));

  perform t.deal(1);
  before := t.id('game'); left_before := (t.as(1, format('public.list_counts(%L)', room)) ->> 'left')::int;
  -- the imposter, someone watching, a stranger and a signed-out phone
  r := t.as(t.phone_of((t.imps())[1]), format('public.veto_word(%L)', before));
  perform t.ok(r = '{"status": "no_word"}', 'the imposter has no word to veto');
  perform t.ok(t.as(8, format('public.veto_word(%L)', before)) ->> 'code' = '42501', 'someone who is not playing cannot veto');
  perform t.ok(t.as(30, format('public.veto_word(%L)', before)) ->> 'code' = '42501', 'someone from another room cannot veto');
  perform t.ok(t.as(0, format('public.veto_word(%L)', before)) ->> 'code' = '42501', 'a signed-out phone cannot veto');
  perform t.ok((select phase = 'clues' and vetoed_by is null from public.games where id = before), 'a refused veto changes nothing');

  perform t.as(8, format('public.join_lobby(%L)', room));  -- arrives after the deal
  crew := (t.crew())[2];
  r := t.veto(crew);
  perform t.ok(r ->> 'status' = 'ok' and r #>> '{next,status}' = 'ok' and t.id('game') <> before, 'a crew member can veto, and a new game is dealt at once');
  select * into g from public.games where id = before;
  perform t.ok(g.phase = 'abandoned' and g.vetoed_by = t.m(crew) and g.finished_at is not null, 'the vetoed game is dropped and says who vetoed it');
  perform t.ok(g.revealed_word is null and g.revealed_imposters is null and g.ended_by is null, 'a veto reveals neither the word nor the imposter');
  g := t.g();
  perform t.ok(g.phase = 'clues' and g.vetoed_by is null and g.starter_id is not null, 'the new game is ready to play');
  perform t.ok((select a.word_id <> b.word_id from public.game_secrets a, public.game_secrets b where a.game_id = before and b.game_id = g.id), 'the new game has a new word');
  perform t.ok((select count(*) = 2 from public.played_words where room_id = room and game_id in (before, g.id)), 'the vetoed word stays scratched off');
  perform t.ok((select count(*) = 8 from public.game_players where game_id = g.id), 'someone who joined the lobby in the meantime is dealt in');
  left_after := (t.as(1, format('public.list_counts(%L)', room)) ->> 'left')::int;
  perform t.ok(left_after = left_before - 1, 'the word count drops for the vetoed word only, never the one being played');
  perform t.ok(t.as((t.crew())[1], format('public.my_card(%L)', g.id)) ->> 'word' = (select secret_text from public.game_secrets where game_id = g.id), 'the crew see the new word');
  perform t.ok(t.as(t.phone_of((t.imps())[1]), format('public.my_card(%L)', g.id)) = '{"role": "imposter"}', 'the new imposter sees nothing');
  -- what the other phones read to show the notice
  c := t.as(3, format('to_jsonb((select vetoed_by from public.games where id = %L))', before)) #>> '{}';
  perform t.ok(c = t.m(crew)::text, 'every phone in the room can read who vetoed');
  c := t.as(30, format('to_jsonb((select count(*) from public.games where id = %L))', before)) #>> '{}';
  perform t.ok(c = '0', 'phones in other rooms cannot');

  -- a late tap for the old word must not touch the new one
  before := t.id('game'); n := (t.crew())[1];
  r := t.as(n, format('public.veto_word(%L)', t.id('vetoed')));
  perform t.ok(r ->> 'status' = 'moved_on' and (t.g()).phase = 'clues', 'a second veto of the same word does nothing to the new one');
  r := t.as(n, format('public.word_said(%L)', t.id('vetoed')));
  perform t.ok(r ->> 'status' = 'moved_on' and (t.g()).phase = 'clues', 'Word said for the old word does not end the new game');
  r := t.veto(n);
  perform t.ok(r #>> '{next,status}' = 'ok', 'the new word can be vetoed too');

  perform t.open();
  r := t.veto((t.crew())[1]);
  perform t.ok(r ->> 'status' = 'moved_on' and (t.g()).phase = 'voting', 'once the vote is open it is too late to veto');
  perform t.as(1, format('public.abandon_game(%L)', t.id('game')));
  perform t.ok((t.g()).vetoed_by is null, 'an abandoned game is not a vetoed one');

  -- with a game master
  perform t.as(8, format('public.become_game_master(%L)', room));
  perform t.deal(1);
  r := t.as(1, format('public.veto_word(%L)', t.id('game')));
  perform t.ok(r ->> 'status' = 'moved_on', 'nothing to veto while the game master is typing');
  perform t.as(8, format('public.set_secret(%L, %L)', t.id('game'), 'Obscure thing'));
  perform t.ok(t.as(8, format('public.veto_word(%L)', t.id('game'))) ->> 'code' = '42501', 'the game master cannot veto their own word');
  r := t.veto((t.crew())[1]); g := t.g();
  perform t.ok(r #>> '{next,status}' = 'ok' and g.phase = 'awaiting_word' and g.game_master_id = t.m(8), 'after a veto the game master types a new word');
  perform t.ok(t.as(1, format('public.my_card(%L)', g.id)) = '{"role": "waiting"}', 'and everyone else waits for it');
  perform t.as(8, format('public.set_secret(%L, %L)', g.id, 'Veto 1'));
  perform t.ok((t.g()).phase = 'clues', 'then the game goes on');
  perform t.as(1, format('public.abandon_game(%L)', g.id));
  perform t.as(8, format('public.stop_game_master(%L)', room));

  -- when a new game can't be dealt
  perform t.deal(1); before := t.id('game'); crew := (t.crew())[1];
  for n in 1..8 loop if n not in (crew, t.phone_of((t.imps())[1])) then perform t.as(n, format('public.leave_lobby(%L)', room)); end if; end loop;
  r := t.veto(crew);
  perform t.ok(r ->> 'status' = 'ok' and r #>> '{next,status}' = 'not_enough_players', 'if too few are left, the veto still counts and there is no new game');
  select * into g from public.games where id = before;
  perform t.ok(g.phase = 'abandoned' and g.vetoed_by = t.m(crew) and private.live_game(room) is null, 'and everyone is back in the lobby');
  for n in 1..8 loop perform t.as(n, format('public.join_lobby(%L)', room)); end loop;
  delete from public.played_words where room_id = room;
  insert into public.played_words (room_id, word_id) select room, id from public.words where list_id = films order by text offset 1;
  perform t.deal(1); before := t.id('game');
  r := t.veto((t.crew())[1]);
  perform t.ok(r ->> 'status' = 'ok' and r #>> '{next,status}' = 'out_of_words' and private.live_game(room) is null, 'vetoing the last word says the lists have run out');

  -- the new deal is a fresh draw: same odds for everyone, whoever was the imposter before
  delete from public.played_words where room_id = room;
  perform t.deal(1);
  create temp table redeal (old_imp uuid, new_imp uuid, vetoer uuid);
  for n in 1..1200 loop
    before := (t.imps())[1]; crew := (t.crew())[1 + n % 7];
    perform t.veto(crew);
    insert into redeal values (before, (t.imps())[1], t.m(crew));
    delete from public.played_words where room_id = room and game_id is distinct from t.id('game');
  end loop;
  select sum((x.c - 150.0) ^ 2 / 150) into chi from (select count(*) c from redeal group by new_imp) x;
  perform t.ok(chi < 29.9, 'after a veto everyone is equally likely to be the imposter');
  perform t.ok((select avg((old_imp = new_imp)::int) between 0.08 and 0.17 from redeal), 'including the imposter from before the veto');
  perform t.ok((select avg((vetoer = new_imp)::int) between 0.08 and 0.17 from redeal), 'and the person who vetoed');
  perform t.as(1, format('public.abandon_game(%L)', t.id('game')));
end $$;

-- ================================================================ copies of played words
do $$
declare
  v_room uuid := t.id('room'); v_other uuid; v_mine uuid; v_theirs uuid; v_one uuid; v_two uuid; v_word uuid; v_copy uuid;
  v_game uuid;
begin
  insert into public.rooms (name, code) values ('Copies elsewhere', 'copieselsewhere') returning id into v_other;
  insert into public.word_lists (name) values ('Copies one') returning id into v_one;
  insert into public.word_lists (name) values ('Copies two') returning id into v_two;
  select id into v_mine from public.word_lists where room_id = v_room limit 1;
  select id into v_theirs from public.word_lists where room_id = v_other limit 1;
  if v_theirs is null then insert into public.word_lists (room_id, name) values (v_other, 'Inside jokes') returning id into v_theirs; end if;
  select id into v_game from public.games where room_id = v_room order by created_at desc limit 1;

  insert into public.words (list_id, text) values (v_one, 'Copied Wörd') returning id into v_word;
  perform t.ok(not exists (select 1 from public.played_words where word_id = v_word), 'a new word starts unplayed');
  insert into public.played_words (room_id, word_id, game_id) values (v_room, v_word, v_game);

  insert into public.words (list_id, text) values (v_two, 'copied word') returning id into v_copy;
  perform t.ok((select array_agg(room_id) = array[v_room] from public.played_words where word_id = v_copy), 'a copy on a shared list counts as played in the room that played it, and only there');
  perform t.ok((select game_id is not distinct from v_game from public.played_words where word_id = v_copy), 'with the same game against it');
  insert into public.words (list_id, text) values (v_mine, 'Copied word') returning id into v_copy;
  perform t.ok(exists (select 1 from public.played_words where word_id = v_copy and room_id = v_room), 'so does a copy on that room''s own list');
  insert into public.words (list_id, text) values (v_theirs, 'Copied word') returning id into v_copy;
  perform t.ok(not exists (select 1 from public.played_words where word_id = v_copy), 'a copy on another room''s list is fresh there');

  delete from public.words where list_id = v_theirs;
  update public.words set list_id = v_theirs where id = v_word;
  perform t.ok((select array_agg(room_id) = array[v_room] from public.played_words where word_id = v_word), 'a moved word keeps its history and is fresh in the new room');
  insert into public.played_words (room_id, word_id) values (v_other, v_word);
  delete from public.words where list_id = v_two;
  update public.words set list_id = v_two where id = v_word;
  perform t.ok((select count(*) = 2 from public.played_words where word_id = v_word), 'moving on to a shared list keeps both rooms'' history');

  insert into public.words (list_id, text) values (v_one, 'Copyed') returning id into v_copy;
  update public.words set text = 'Copied word' where id = v_copy;
  perform t.ok((select count(*) = 2 from public.played_words where word_id = v_copy), 'fixing a typo into a played word marks it too');

  delete from public.word_lists where id in (v_one, v_two);
  delete from public.rooms where id = v_other;
  delete from public.words where list_id = v_mine and normalized = private.normalize_word('Copied word');
end $$;

-- ================================================================ is it fair?
do $$
declare n int; i int; chi_imp float; chi_start float; first_row float; same float; deals int := 2000;
begin
  for n in 5..8 loop perform t.as(n, format('public.join_lobby(%L)', t.id('room'))); end loop;
  create temp table fair (imp uuid, starter uuid, first_row uuid);
  for i in 1..deals loop
    perform t.deal(1);
    insert into fair select (t.imps())[1], (t.g()).starter_id, (select member_id from public.game_players where game_id = t.id('game') order by ctid limit 1);
    update public.games set phase = 'abandoned' where id = t.id('game');
    delete from public.played_words where room_id = t.id('room');
  end loop;
  select sum((c - deals / 8.0) ^ 2 / (deals / 8.0)) into chi_imp from (select count(*) c from fair group by imp) x;
  select sum((c - deals / 8.0) ^ 2 / (deals / 8.0)) into chi_start from (select count(*) c from fair group by starter) x;
  select avg((imp = starter)::int), avg((imp = fair.first_row)::int) into same, first_row from fair;
  -- 7 degrees of freedom: above 29.9 happens by chance once in 10,000 runs
  perform t.ok((select count(distinct imp) = 8 from fair) and chi_imp < 29.9, 'every player is the imposter equally often');
  perform t.ok(chi_start < 29.9, 'every player starts equally often');
  perform t.ok(same between 0.09 and 0.16, 'who starts says nothing about who the imposter is');
  perform t.ok(first_row between 0.09 and 0.16, 'the order of the player list says nothing either');
  raise notice 'over % deals: imposter spread %, starter spread %, imposter starts %, imposter listed first %', deals, round(chi_imp::numeric, 1), round(chi_start::numeric, 1), round(same::numeric, 3), round(first_row::numeric, 3);
end $$;

select count(*) filter (where ok) || ' passed, ' || count(*) filter (where not ok) || ' failed' from t.results;
rollback;
