\set ON_ERROR_STOP on
\pset tuples_only on
\pset format unaligned
set client_min_messages = notice;

-- ---------------------------------------------------------------- fixtures (as owner)
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-0000-0000-000000000001', null, true),   -- Alice's phone
  ('a0000000-0000-0000-0000-000000000002', null, true),   -- Bob's phone
  ('a0000000-0000-0000-0000-000000000003', null, true),   -- Carol's phone
  ('a0000000-0000-0000-0000-000000000004', null, true),   -- Dave's phone
  ('a0000000-0000-0000-0000-000000000005', null, true),   -- a phone in another friend group
  ('a0000000-0000-0000-0000-000000000009', null, true),   -- a brand-new phone
  ('a0000000-0000-0000-0000-0000000000ad', 'admin@example.com', false);
insert into public.admins (user_id) values ('a0000000-0000-0000-0000-0000000000ad');

insert into public.rooms (id, code, name) values
  ('b0000000-0000-0000-0000-000000000001', 'abcdefgh12', 'Group one'),
  ('b0000000-0000-0000-0000-000000000002', 'zyxwvuts98', 'Group two');

insert into public.room_members (id, room_id, display_name, user_id, in_lobby) values
  ('c0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'Alice', 'a0000000-0000-0000-0000-000000000001', true),
  ('c0000000-0000-0000-0000-000000000002', 'b0000000-0000-0000-0000-000000000001', 'Bob',   'a0000000-0000-0000-0000-000000000002', true),
  ('c0000000-0000-0000-0000-000000000003', 'b0000000-0000-0000-0000-000000000001', 'Carol', 'a0000000-0000-0000-0000-000000000003', true),
  ('c0000000-0000-0000-0000-000000000004', 'b0000000-0000-0000-0000-000000000001', 'Dave',  'a0000000-0000-0000-0000-000000000004', true),
  ('c0000000-0000-0000-0000-000000000005', 'b0000000-0000-0000-0000-000000000002', 'Erin',  'a0000000-0000-0000-0000-000000000005', true);

insert into public.word_lists (id, room_id, name) values
  ('d0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'Inside jokes'),
  ('d0000000-0000-0000-0000-000000000002', 'b0000000-0000-0000-0000-000000000002', 'Inside jokes');

insert into public.words (id, list_id, text, added_by) values
  ('e0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000001', 'The braai incident', 'c0000000-0000-0000-0000-000000000001'),
  ('e0000000-0000-0000-0000-000000000002', (select id from public.word_lists where name = 'Music'), 'Beyoncé', null);

insert into public.room_lists (room_id, list_id)
  select 'b0000000-0000-0000-0000-000000000001', id from public.word_lists
  where room_id is null or room_id = 'b0000000-0000-0000-0000-000000000001';

insert into public.games (id, room_id, mode, phase, imposter_count, starter_id, steal_enabled, vote_number, vote_attempt)
  values ('f0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001',
          'normal', 'voting', 1, 'c0000000-0000-0000-0000-000000000001', false, 1, 1);
insert into public.game_players (game_id, member_id)
  select 'f0000000-0000-0000-0000-000000000001', id from public.room_members
  where room_id = 'b0000000-0000-0000-0000-000000000001';
insert into public.game_secrets (game_id, word_id, secret_text, imposter_ids) values
  ('f0000000-0000-0000-0000-000000000001', 'e0000000-0000-0000-0000-000000000001',
   'The braai incident', array['c0000000-0000-0000-0000-000000000002'::uuid]);
insert into public.played_words (room_id, word_id, game_id) values
  ('b0000000-0000-0000-0000-000000000001', 'e0000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001');
insert into public.votes (game_id, vote_number, attempt, voter_id, target_id) values
  ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000002'),
  ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000003', 'c0000000-0000-0000-0000-000000000002');

-- ---------------------------------------------------------------- word matching
select case when private.normalize_word('Beyoncé') = 'beyonce' then 'PASS' else 'FAIL' end || ': Beyoncé matches beyonce';
select case when private.normalize_word('Spider-Man') = private.normalize_word('spider man') then 'PASS' else 'FAIL' end || ': Spider-Man matches spider man';
select case when private.normalize_word('  Taylor   SWIFT! ') = 'taylorswift' then 'PASS' else 'FAIL' end || ': spacing, capitals and punctuation ignored';
select case when (select normalized from public.words where id = 'e0000000-0000-0000-0000-000000000002') = 'beyonce' then 'PASS' else 'FAIL' end || ': normalized column is filled in';

-- ---------------------------------------------------------------- table rules (as owner)
do $$ begin
  insert into public.words (list_id, text) values ((select id from public.word_lists where name = 'Music'), 'BEYONCE!');
  raise notice 'FAIL: duplicate word allowed in the same list';
exception when unique_violation then raise notice 'PASS: duplicate word in the same list is refused';
end $$;

do $$ begin
  insert into public.words (list_id, text) values ((select id from public.word_lists where name = 'Music'), '!!!');
  raise notice 'FAIL: word with no letters allowed';
exception when check_violation then raise notice 'PASS: word with no letters is refused';
end $$;

do $$ begin
  insert into public.room_lists (room_id, list_id) values ('b0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000002');
  raise notice 'FAIL: a room ticked another room''s list';
exception when raise_exception then raise notice 'PASS: a room cannot tick another room''s list';
end $$;

do $$ begin
  insert into public.games (room_id, mode, phase, imposter_count, steal_enabled)
    values ('b0000000-0000-0000-0000-000000000001', 'normal', 'clues', 1, false);
  raise notice 'FAIL: two live games in one room';
exception when unique_violation then raise notice 'PASS: only one live game per room';
end $$;

do $$ begin
  insert into public.votes (game_id, vote_number, attempt, voter_id, target_id)
    values ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000004', 'c0000000-0000-0000-0000-000000000004');
  raise notice 'FAIL: self vote allowed';
exception when check_violation then raise notice 'PASS: no voting for yourself';
end $$;

do $$ begin
  insert into public.votes (game_id, vote_number, attempt, voter_id, target_id)
    values ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000004', 'c0000000-0000-0000-0000-000000000005');
  raise notice 'FAIL: a vote for someone outside the game';
exception when foreign_key_violation then raise notice 'PASS: only players in the game can be voted for';
end $$;

do $$ begin
  insert into public.votes (game_id, vote_number, attempt, voter_id, target_id, locked_at)
    values ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000004', null, null);
  raise notice 'FAIL: empty unlocked vote allowed';
exception when check_violation then raise notice 'PASS: a vote row needs a pick unless marked away';
end $$;

do $$ begin
  insert into public.votes (game_id, vote_number, attempt, voter_id, target_id, locked_at)
    values ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000004', null, now());
  raise notice 'PASS: marking someone away is allowed';
  raise exception 'undo';
exception when raise_exception then null;
end $$;

do $$ begin
  update public.room_members set is_game_master = true where room_id = 'b0000000-0000-0000-0000-000000000001';
  raise notice 'FAIL: two game masters in one room';
exception when unique_violation then raise notice 'PASS: at most one game master per room';
end $$;

do $$ begin
  update public.room_members set in_lobby = false, is_game_master = true where id = 'c0000000-0000-0000-0000-000000000004';
  raise notice 'FAIL: game master outside the lobby';
exception when check_violation then raise notice 'PASS: the game master must be in the lobby';
end $$;

do $$ begin
  insert into public.room_members (room_id, display_name) values ('b0000000-0000-0000-0000-000000000001', ' alice ');
  raise notice 'FAIL: duplicate name in a room';
exception when unique_violation then raise notice 'PASS: names are unique within a room, ignoring capitals and spaces';
end $$;

select case when count(*) = 6 then 'PASS' else 'FAIL' end || ': 6 tables send live updates'
  from pg_publication_tables where pubname = 'supabase_realtime';

-- ---------------------------------------------------------------- Alice's phone (in group one, crew)
begin;
set local role authenticated;
set local request.jwt.claim.sub = 'a0000000-0000-0000-0000-000000000001';
select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': Alice sees only her room'           from public.rooms;
select case when count(*) = 4 then 'PASS' else 'FAIL' end || ': Alice sees her room''s 4 regulars'  from public.room_members;
select case when count(*) = 9 then 'PASS' else 'FAIL' end || ': Alice sees 8 shared list names + her room''s list' from public.word_lists;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot read any words'        from public.words;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot read game_secrets'     from public.game_secrets;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot read the played pile'  from public.played_words;
select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': Alice sees her room''s game'        from public.games;
select case when count(*) = 4 then 'PASS' else 'FAIL' end || ': Alice sees who is playing'          from public.game_players;
select case when count(*) = 2 then 'PASS' else 'FAIL' end || ': Alice sees the live picks'          from public.votes;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice is not an admin'              from public.admins;
with u as (update public.games set phase = 'finished' returning 1)
  select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot change a game directly' from u;
with d as (delete from public.room_members returning 1)
  select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot delete regulars' from d;
with u as (update public.rooms set code = 'hijacked' returning 1)
  select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot change her room''s code' from u;
with u as (update public.room_members set display_name = 'Prank' where display_name = 'Bob' returning 1)
  select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': Alice cannot rename Bob' from u;
do $$ begin
  insert into public.rooms (code, name) values ('qwertyuiop', 'Sneaky');
  raise notice 'FAIL: a phone created a room directly';
exception when insufficient_privilege then raise notice 'PASS: phones cannot write to tables directly';
end $$;
do $$ begin
  insert into public.votes (game_id, vote_number, attempt, voter_id, target_id)
    values ('f0000000-0000-0000-0000-000000000001', 1, 1, 'c0000000-0000-0000-0000-000000000004', 'c0000000-0000-0000-0000-000000000002');
  raise notice 'FAIL: a phone voted directly';
exception when insufficient_privilege then raise notice 'PASS: votes only go in through the game functions';
end $$;
rollback;

-- ---------------------------------------------------------------- a phone in another friend group
begin;
set local role authenticated;
set local request.jwt.claim.sub = 'a0000000-0000-0000-0000-000000000005';
select case when count(*) = 1 and min(name) = 'Group two' then 'PASS' else 'FAIL' end || ': other group sees only its own room' from public.rooms;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': other group cannot see group one''s game' from public.games;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': other group cannot see group one''s votes' from public.votes;
select case when count(*) = 9 then 'PASS' else 'FAIL' end || ': other group sees shared list names + its own list only' from public.word_lists;
rollback;

-- ---------------------------------------------------------------- a brand-new phone
begin;
set local role authenticated;
set local request.jwt.claim.sub = 'a0000000-0000-0000-0000-000000000009';
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': a new phone sees no rooms until it claims a name' from public.rooms;
select case when count(*) = 8 then 'PASS' else 'FAIL' end || ': a new phone sees only the shared list names' from public.word_lists;
rollback;

-- ---------------------------------------------------------------- the admin (Google sign-in)
begin;
set local role authenticated;
set local request.jwt.claim.sub = 'a0000000-0000-0000-0000-0000000000ad';
select case when count(*) = 2 then 'PASS' else 'FAIL' end || ': admin sees every room'               from public.rooms;
select case when count(*) = 2 then 'PASS' else 'FAIL' end || ': admin sees every word'               from public.words;
select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': admin sees the played pile'          from public.played_words;
select case when count(*) = 0 then 'PASS' else 'FAIL' end || ': admin still cannot read game_secrets' from public.game_secrets;
select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': admin can see their own admin row'   from public.admins;
insert into public.words (list_id, text) values ((select id from public.word_lists where name = 'Music'), 'Doja Cat');
select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': admin can add and fix words directly' from public.words where normalized = 'dojacat';
with u as (update public.rooms set code = 'grouponenew' where code = 'abcdefgh12' returning 1)
  select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': admin can change a room''s code' from u;
do $$ begin
  update public.rooms set code = 'zyxwvuts98' where code = 'grouponenew';
  raise notice 'FAIL: admin gave two rooms one code';
exception when unique_violation then raise notice 'PASS: even the admin cannot give two rooms one code';
end $$;
with u as (update public.room_members set display_name = 'Bobby' where display_name = 'Bob' returning 1)
  select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': admin can rename a regular' from u;
with d as (delete from public.rooms where code = 'zyxwvuts98' returning 1)
  select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': admin can delete a room' from d;
rollback;

-- ---------------------------------------------------------------- no sign-in at all
begin;
set local role anon;
do $$ begin
  perform 1 from public.rooms;
  raise notice 'FAIL: signed-out visitor read rooms';
exception when insufficient_privilege then raise notice 'PASS: nothing is readable without signing in';
end $$;
rollback;

-- ---------------------------------------------------------------- deleting a room cleans up
begin;
delete from public.rooms where id = 'b0000000-0000-0000-0000-000000000001';
select case when (select count(*) from public.games) = 0
             and (select count(*) from public.room_members where room_id = 'b0000000-0000-0000-0000-000000000001') = 0
             and (select count(*) from public.words where list_id = 'd0000000-0000-0000-0000-000000000001') = 0
             and (select count(*) from public.words where text = 'Beyoncé') = 1
        then 'PASS' else 'FAIL' end || ': deleting a room removes its games, regulars and own list, not shared words';
rollback;

-- ---------------------------------------------------------------- room codes the group picks
begin;
select case when private.normalize_word('Friday Lot 🎲🕵️') = 'fridaylot'
             and private.normalize_word('FRÍDAY-lot!!') = 'fridaylot' then 'PASS' else 'FAIL' end
       || ': capitals, spaces, accents and emoji drop out of a code';
insert into public.rooms (code, name) values (private.normalize_word('Friday Lot 🎲'), 'Friday lot');
select case when count(*) = 1 then 'PASS' else 'FAIL' end || ': a group chat name works as a code' from public.rooms where code = 'fridaylot';
do $$ begin
  insert into public.rooms (code, name) values (private.normalize_word('FRIDAY LOT'), 'Another group');
  raise notice 'FAIL: two rooms share a code';
exception when unique_violation then raise notice 'PASS: two rooms cannot share a code';
end $$;
do $$ begin
  insert into public.rooms (code, name) values (private.normalize_word('🎲🎲🎲'), 'Only emoji');
  raise notice 'FAIL: a code with no letters was accepted';
exception when check_violation then raise notice 'PASS: a code needs at least 3 letters or numbers';
end $$;
update public.rooms set code = 'fridaylegends' where code = 'fridaylot';
insert into public.rooms (code, name) values ('fridaylot', 'Free again');
select case when count(*) = 2 then 'PASS' else 'FAIL' end || ': a room can change its code, which frees the old one' from public.rooms where code in ('fridaylot', 'fridaylegends');
rollback;
