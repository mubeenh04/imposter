-- Imposter: game functions
-- Every tap in the app calls one of these. They check the house rules, then make the change.
--
-- How they work
-- * Each one runs as the database owner, so it must check who is asking before it does
--   anything. private.my_member() and private.open_game() do that.
-- * Each one locks its room first (private.touch_room), so two phones tapping at the same
--   moment take turns: only one Deal starts a game, and the last lock-in counts the votes once.
-- * They answer with a status the app can act on, like {"status": "taken"}. Errors are only
--   for things the app should never ask for, like a game in someone else's room.
-- * "moved_on" means another phone got there first. The app just shows where the game is now.


-- ------------------------------------------------------------------ helpers (not callable by phones)

-- The phone that is asking.
create function private.my_phone()
returns uuid
language plpgsql stable set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  return auth.uid();
end
$$;

-- The name this phone is using in a room. Stops anyone who isn't in the room.
create function private.my_member(p_room uuid)
returns uuid
language plpgsql stable set search_path = ''
as $$
declare
  v_member uuid;
begin
  select m.id into v_member from public.room_members m
  where m.room_id = p_room and m.user_id = private.my_phone();
  if v_member is null then
    raise exception 'You''re not in this room.' using errcode = '42501';
  end if;
  return v_member;
end
$$;

-- Tidies typed text: no spaces at the ends, single spaces inside.
create function private.tidy(p_text text, p_max int, p_what text)
returns text
language plpgsql immutable set search_path = ''
as $$
declare
  v_text text := btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'));
begin
  if v_text = '' then
    raise exception '% can''t be empty.', p_what;
  elsif char_length(v_text) > p_max then
    raise exception '% can be up to % characters.', p_what, p_max;
  end if;
  return v_text;
end
$$;

-- Empties a room's lobby and drops a half-played game. Names, words and history stay.
create function private.clear_lobby(p_room uuid)
returns void
language plpgsql set search_path = ''
as $$
begin
  update public.room_members
     set in_lobby = false, is_game_master = false, lobby_joined_at = null
   where room_id = p_room and in_lobby;
  update public.games
     set phase = 'abandoned', finished_at = now()
   where room_id = p_room and phase not in ('finished', 'abandoned');
end
$$;

-- Locks the room, clears it if it has been quiet for 12 hours, and notes that it's in use.
create function private.touch_room(p_room uuid)
returns void
language plpgsql set search_path = ''
as $$
declare
  v_last timestamptz;
begin
  select r.last_activity_at into v_last from public.rooms r where r.id = p_room for no key update;
  if v_last < now() - interval '12 hours' then
    perform private.clear_lobby(p_room);
  end if;
  -- Every phone hears about changes to its room, so don't write this on every tap.
  update public.rooms set last_activity_at = now()
   where id = p_room and last_activity_at < now() - interval '5 minutes';
end
$$;

-- Runs on a timer (next migration), so a quiet lobby empties even if nobody opens the app.
create function private.clear_quiet_rooms()
returns void
language plpgsql set search_path = ''
as $$
declare
  v_room uuid;
begin
  for v_room in
    select r.id from public.rooms r
    where r.last_activity_at < now() - interval '12 hours'
      and (exists (select 1 from public.room_members m where m.room_id = r.id and m.in_lobby)
        or exists (select 1 from public.games g where g.room_id = r.id and g.phase not in ('finished', 'abandoned')))
    for no key update of r
  loop
    perform private.clear_lobby(v_room);
  end loop;
end
$$;

-- The room's game in progress, if there is one.
create function private.live_game(p_room uuid)
returns uuid
language sql stable set search_path = ''
as $$
  select g.id from public.games g where g.room_id = p_room and g.phase not in ('finished', 'abandoned')
$$;

-- Checks you're in the game's room, locks the room and returns the game as it is now.
create function private.open_game(p_game uuid)
returns public.games
language plpgsql set search_path = ''
as $$
declare
  v_room uuid;
  g public.games;
begin
  select x.room_id into v_room from public.games x where x.id = p_game;
  perform private.my_member(v_room);
  perform private.touch_room(v_room);
  select * into g from public.games x where x.id = p_game;
  return g;
end
$$;

create function private.moved_on(g public.games)
returns jsonb
language sql immutable set search_path = ''
as $$
  select jsonb_build_object('status', 'moved_on', 'phase', g.phase)
$$;

-- Frees whatever other name this phone has in the room. Answers false if that name is in the
-- game being played, so nobody can hop onto a friend's name to see their card.
create function private.free_other_name(p_room uuid, p_phone uuid, p_keep uuid)
returns boolean
language plpgsql set search_path = ''
as $$
declare
  v_other uuid;
  v_live uuid := private.live_game(p_room);
begin
  select m.id into v_other from public.room_members m
  where m.room_id = p_room and m.user_id = p_phone and m.id is distinct from p_keep;
  if v_other is null then
    return true;
  end if;
  if exists (select 1 from public.game_players p where p.game_id = v_live and p.member_id = v_other)
     or exists (select 1 from public.games g where g.id = v_live and g.game_master_id = v_other) then
    return false;
  end if;
  update public.room_members
     set user_id = null, in_lobby = false, is_game_master = false, lobby_joined_at = null
   where id = v_other;
  return true;
end
$$;

-- Scratches a word off for one room, wherever it appears in the lists that room can use.
create function private.scratch_off(p_room uuid, p_game uuid, p_normalized text)
returns void
language sql set search_path = ''
as $$
  insert into public.played_words (room_id, word_id, game_id)
  select p_room, w.id, p_game
  from public.words w
  join public.word_lists l on l.id = w.list_id
  where w.normalized = p_normalized and (l.room_id is null or l.room_id = p_room)
  on conflict do nothing
$$;

-- Where a typed word already is, looking at the room's own list and every shared list.
create function private.find_word(p_room uuid, p_normalized text)
returns table (word_id uuid, word_text text, list_name text, played boolean)
language sql stable set search_path = ''
as $$
  select w.id, w.text, l.name,
         exists (select 1 from public.played_words p where p.room_id = p_room and p.word_id = w.id)
  from public.words w
  join public.word_lists l on l.id = w.list_id
  where w.normalized = p_normalized and (l.room_id is null or l.room_id = p_room)
  order by (l.room_id is not null) desc, l.name
  limit 1
$$;

-- Ends a game and shows everyone the answers.
create function private.finish_game(p_game uuid, p_ended_by text)
returns void
language sql set search_path = ''
as $$
  update public.games g
     set phase = 'finished', ended_by = p_ended_by, finished_at = now(),
         revealed_imposters = s.imposter_ids, revealed_word = s.secret_text
    from public.game_secrets s
   where g.id = p_game and s.game_id = g.id
$$;

-- Counts the vote once everyone has locked in or been marked away.
create function private.count_votes(p_game uuid)
returns void
language plpgsql set search_path = ''
as $$
declare
  g public.games;
  v_top uuid[];
begin
  select * into g from public.games x where x.id = p_game;
  if g.phase <> 'voting' then
    return;
  end if;

  if exists (
    select 1 from public.game_players p
    where p.game_id = g.id and not exists (
      select 1 from public.votes v
      where v.game_id = g.id and v.vote_number = g.vote_number and v.attempt = g.vote_attempt
        and v.voter_id = p.member_id and v.locked_at is not null)
  ) then
    return;  -- still waiting for someone
  end if;

  select array_agg(t.target_id) into v_top
  from (
    select v.target_id, rank() over (order by count(*) desc) as place
    from public.votes v
    where v.game_id = g.id and v.vote_number = g.vote_number and v.attempt = g.vote_attempt
      and v.target_id is not null
    group by v.target_id
  ) t
  where t.place = 1;

  if v_top is null then
    -- Everyone was marked away, so ask again.
    update public.games set vote_attempt = g.vote_attempt + 1 where id = g.id;
    return;
  elsif cardinality(v_top) > 1 then
    -- A tie: vote again, between the tied players only.
    update public.games set vote_attempt = g.vote_attempt + 1, vote_candidates = v_top where id = g.id;
    return;
  end if;

  update public.game_players set voted_out_in = g.vote_number
   where game_id = g.id and member_id = v_top[1];

  if g.vote_number < g.imposter_count then
    -- Two imposters: straight on to the second vote. No roles are shown yet.
    update public.games set vote_number = g.vote_number + 1, vote_attempt = 1, vote_candidates = null
     where id = g.id;
  elsif g.steal_enabled and exists (
    select 1 from public.game_players p
    join public.game_secrets s on s.game_id = p.game_id
    where p.game_id = g.id and p.voted_out_in is not null and p.member_id = any (s.imposter_ids)
  ) then
    -- Show the imposters but not the word, so whoever was caught can guess it.
    update public.games set phase = 'steal', ended_by = 'vote', revealed_imposters = s.imposter_ids
      from public.game_secrets s
     where games.id = g.id and s.game_id = g.id;
  else
    perform private.finish_game(g.id, 'vote');
  end if;
end
$$;


-- ------------------------------------------------------------------ rooms and people

-- Starts a room. Whoever starts it gives their name and goes straight into the lobby.
create function public.create_room(p_name text, p_code text, p_my_name text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_phone   uuid := private.my_phone();
  v_name    text := private.tidy(p_name, 40, 'The room name');
  v_my_name text := private.tidy(p_my_name, 30, 'Your name');
  v_code    text := private.normalize_word(coalesce(p_code, ''));
  v_room    uuid;
  v_member  uuid;
begin
  if v_code !~ '^[a-z0-9]{3,40}$' then
    raise exception 'A room code needs 3 to 40 letters or numbers.';
  end if;

  insert into public.rooms (code, name, created_by) values (v_code, v_name, v_phone)
  on conflict (code) do nothing
  returning id into v_room;
  if v_room is null then
    return jsonb_build_object('status', 'taken');
  end if;

  insert into public.room_members (room_id, display_name, user_id, in_lobby, lobby_joined_at)
  values (v_room, v_my_name, v_phone, true, now())
  returning id into v_member;

  insert into public.word_lists (room_id, name) values (v_room, 'Inside jokes');
  insert into public.room_lists (room_id, list_id)
  select v_room, l.id from public.word_lists l where l.room_id is null or l.room_id = v_room;

  return jsonb_build_object('status', 'ok', 'room_id', v_room, 'code', v_code, 'member_id', v_member);
end
$$;

-- Looks up a room by its code, for the "Who are you?" screen.
create function public.open_room(p_code text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_phone uuid := private.my_phone();
  r public.rooms;
begin
  select * into r from public.rooms x where x.code = private.normalize_word(coalesce(p_code, ''));
  if r.id is null then
    return jsonb_build_object('status', 'not_found');
  end if;
  return jsonb_build_object(
    'status', 'ok', 'room_id', r.id, 'name', r.name, 'code', r.code,
    'me', (select m.id from public.room_members m where m.room_id = r.id and m.user_id = v_phone),
    'names', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'member_id', m.id, 'name', m.display_name,
               'in_use', m.in_lobby and m.user_id is not null and m.user_id <> v_phone)
             order by m.created_at, m.display_name), '[]')
      from public.room_members m where m.room_id = r.id));
end
$$;

-- The rooms this phone has joined, latest first, for Home and Join a room.
create function public.my_rooms()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'room_id', r.id, 'name', r.name, 'code', r.code,
           'member_id', m.id, 'my_name', m.display_name, 'last_game_at', last_game.at)
         order by coalesce(last_game.at, r.created_at) desc), '[]')
  from public.room_members m
  join public.rooms r on r.id = m.room_id
  left join lateral (select max(g.created_at) as at from public.games g where g.room_id = r.id) last_game on true
  where m.user_id = private.my_phone()
$$;

-- Tap your name: this phone takes it over from any other phone and joins the lobby.
create function public.claim_name(p_member uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_phone uuid := private.my_phone();
  v_room  uuid;
begin
  select m.room_id into v_room from public.room_members m where m.id = p_member;
  if v_room is null then
    return jsonb_build_object('status', 'gone');  -- the admin removed that name
  end if;
  perform private.touch_room(v_room);
  if not private.free_other_name(v_room, v_phone, p_member) then
    return jsonb_build_object('status', 'game_running');
  end if;
  update public.room_members
     set user_id = v_phone, lobby_joined_at = case when in_lobby then lobby_joined_at else now() end, in_lobby = true
   where id = p_member;
  if not found then
    return jsonb_build_object('status', 'gone');
  end if;
  return jsonb_build_object('status', 'ok', 'room_id', v_room, 'member_id', p_member);
end
$$;

-- New here? Adds your name to the room and joins the lobby.
create function public.add_me(p_room uuid, p_name text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_phone  uuid := private.my_phone();
  v_name   text := private.tidy(p_name, 30, 'Your name');
  v_member uuid;
begin
  perform private.touch_room(p_room);
  if not exists (select 1 from public.rooms r where r.id = p_room) then
    return jsonb_build_object('status', 'gone');  -- the admin deleted the room
  end if;
  if exists (select 1 from public.room_members m
             where m.room_id = p_room and lower(btrim(m.display_name)) = lower(v_name)) then
    return jsonb_build_object('status', 'taken');
  end if;
  if not private.free_other_name(p_room, v_phone, null) then
    return jsonb_build_object('status', 'game_running');
  end if;
  insert into public.room_members (room_id, display_name, user_id, in_lobby, lobby_joined_at)
  values (p_room, v_name, v_phone, true, now())
  returning id into v_member;
  return jsonb_build_object('status', 'ok', 'room_id', p_room, 'member_id', v_member);
end
$$;

-- Changes your own name. Only the admin can change anyone else's.
create function public.rename_me(p_room uuid, p_name text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_me   uuid := private.my_member(p_room);
  v_name text := private.tidy(p_name, 30, 'Your name');
begin
  perform private.touch_room(p_room);
  if exists (select 1 from public.room_members m
             where m.room_id = p_room and m.id <> v_me and lower(btrim(m.display_name)) = lower(v_name)) then
    return jsonb_build_object('status', 'taken');
  end if;
  update public.room_members set display_name = v_name where id = v_me;
  return jsonb_build_object('status', 'ok');
end
$$;

create function public.join_lobby(p_room uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_me uuid := private.my_member(p_room);
begin
  perform private.touch_room(p_room);
  update public.room_members set in_lobby = true, lobby_joined_at = now() where id = v_me and not in_lobby;
  return jsonb_build_object('status', 'ok', 'member_id', v_me);
end
$$;

create function public.leave_lobby(p_room uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_me uuid := private.my_member(p_room);
begin
  perform private.touch_room(p_room);
  update public.room_members set in_lobby = false, is_game_master = false, lobby_joined_at = null
   where id = v_me and in_lobby;
  return jsonb_build_object('status', 'ok');
end
$$;

-- Takes out someone who has gone home. Nobody can put someone else in.
create function public.remove_from_lobby(p_member uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_room uuid;
begin
  select m.room_id into v_room from public.room_members m where m.id = p_member;
  perform private.my_member(v_room);
  perform private.touch_room(v_room);
  update public.room_members set in_lobby = false, is_game_master = false, lobby_joined_at = null
   where id = p_member and in_lobby;
  return jsonb_build_object('status', 'ok');
end
$$;

create function public.become_game_master(p_room uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_me uuid := private.my_member(p_room);
begin
  perform private.touch_room(p_room);
  if private.live_game(p_room) is not null then
    return jsonb_build_object('status', 'game_running');
  end if;
  if exists (select 1 from public.room_members m where m.room_id = p_room and m.is_game_master and m.id <> v_me) then
    return jsonb_build_object('status', 'taken');
  end if;
  update public.room_members
     set is_game_master = true, lobby_joined_at = coalesce(lobby_joined_at, now()), in_lobby = true
   where id = v_me and not is_game_master;
  return jsonb_build_object('status', 'ok');
end
$$;

create function public.stop_game_master(p_room uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_me uuid := private.my_member(p_room);
begin
  perform private.touch_room(p_room);
  if private.live_game(p_room) is not null then
    return jsonb_build_object('status', 'game_running');
  end if;
  update public.room_members set is_game_master = false where id = v_me and is_game_master;
  return jsonb_build_object('status', 'ok');
end
$$;

-- The ticked lists. Send every list that should be ticked.
create function public.set_room_lists(p_room uuid, p_lists uuid[])
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.my_member(p_room);
  perform private.touch_room(p_room);
  delete from public.room_lists where room_id = p_room and list_id <> all (coalesce(p_lists, '{}'));
  insert into public.room_lists (room_id, list_id)
  select distinct p_room, x from unnest(p_lists) as x
  on conflict do nothing;
  return jsonb_build_object('status', 'ok');
end
$$;

-- Steal on or off. A game that's already been dealt keeps the setting it started with.
create function public.set_steal(p_room uuid, p_on boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.my_member(p_room);
  perform private.touch_room(p_room);
  update public.rooms set steal_enabled = p_on where id = p_room and steal_enabled <> p_on;
  return jsonb_build_object('status', 'ok');
end
$$;


-- ------------------------------------------------------------------ words

-- Adds a word blind. It never shows what's on the list, only that a word is there already.
create function public.add_word(p_room uuid, p_list uuid, p_text text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_me   uuid := private.my_member(p_room);
  v_key  text := private.normalize_word(coalesce(p_text, ''));
  v_text text;
  v_list text;
begin
  if v_key = '' then
    return jsonb_build_object('status', 'empty');
  end if;
  v_text := private.tidy(p_text, 60, 'A word');
  if not exists (select 1 from public.word_lists l
                 where l.id = p_list and (l.room_id is null or l.room_id = p_room)) then
    raise exception 'That list isn''t one of this room''s.' using errcode = '42501';
  end if;
  perform private.touch_room(p_room);

  select f.list_name into v_list from private.find_word(p_room, v_key) f;
  if v_list is not null then
    return jsonb_build_object('status', 'duplicate', 'list', v_list);
  end if;
  insert into public.words (list_id, text, added_by) values (p_list, v_text, v_me)
  on conflict (list_id, normalized) do nothing;
  if not found then  -- another room added it at the same moment
    select l.name into v_list from public.word_lists l where l.id = p_list;
    return jsonb_build_object('status', 'duplicate', 'list', v_list);
  end if;
  return jsonb_build_object('status', 'added');
end
$$;

-- What's left in each list, for room settings. While a game is on, the counts stay as they
-- were before the deal. Otherwise an imposter could see which list had just gone down by one.
create function public.list_counts(p_room uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_live public.games;
begin
  perform private.my_member(p_room);
  select * into v_live from public.games g where g.id = private.live_game(p_room);
  return (
    with lists as (
      select l.id, l.name, l.room_id is not null as own, l.created_at,
             exists (select 1 from public.room_lists t where t.room_id = p_room and t.list_id = l.id) as ticked
      from public.word_lists l
      where l.room_id is null or l.room_id = p_room
    ), state as (
      select w.list_id, w.normalized,
             p.word_id is null or (v_live.id is not null and p.game_id = v_live.id and w.created_at < v_live.created_at) as fresh,
             p.word_id is not null and (v_live.id is null or p.game_id is distinct from v_live.id) as played
      from public.words w
      join lists l on l.id = w.list_id
      left join public.played_words p on p.word_id = w.id and p.room_id = p_room
    )
    select jsonb_build_object(
      'status', 'ok',
      'left', (select count(distinct s.normalized) from state s join lists l on l.id = s.list_id where l.ticked and s.fresh),
      'played', (select count(distinct s.normalized) from state s where s.played),
      'lists', (
        select jsonb_agg(jsonb_build_object(
                 'list_id', l.id, 'name', l.name, 'own', l.own, 'ticked', l.ticked,
                 'left', (select count(*) from state s where s.list_id = l.id and s.fresh))
               order by l.own desc, l.created_at, l.name)
        from lists l)));
end
$$;

-- Puts the room's played words back, for when the lists run out.
create function public.recycle_words(p_room uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_live uuid;
begin
  perform private.my_member(p_room);
  perform private.touch_room(p_room);
  v_live := private.live_game(p_room);
  delete from public.played_words
   where room_id = p_room and (v_live is null or game_id is distinct from v_live);
  return jsonb_build_object('status', 'ok');
end
$$;


-- ------------------------------------------------------------------ the game

-- Deals a game to everyone in the lobby.
create function public.deal(p_room uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_live      uuid;
  v_gm        uuid;
  v_shuffled  uuid[];
  v_count     int;
  v_imposters int;
  v_word      public.words;
  v_game      uuid;
begin
  perform private.my_member(p_room);
  perform private.touch_room(p_room);

  v_live := private.live_game(p_room);
  if v_live is not null then
    return jsonb_build_object('status', 'game_running', 'game_id', v_live);
  end if;

  select m.id into v_gm from public.room_members m where m.room_id = p_room and m.is_game_master;
  select coalesce(array_agg(m.id order by gen_random_uuid()), '{}') into v_shuffled
  from public.room_members m
  where m.room_id = p_room and m.in_lobby and not m.is_game_master;
  v_count := cardinality(v_shuffled);
  if v_count < 3 then
    return jsonb_build_object('status', 'not_enough_players', 'players', v_count);
  end if;
  v_imposters := case when v_count >= 12 then 2 else 1 end;

  if v_gm is null then
    select w.* into v_word
    from public.words w
    join public.room_lists t on t.list_id = w.list_id and t.room_id = p_room
    where not exists (select 1 from public.played_words p where p.room_id = p_room and p.word_id = w.id)
    order by gen_random_uuid()
    limit 1;
    if v_word.id is null then
      return jsonb_build_object('status', 'out_of_words', 'played', (
        select count(*) from public.played_words p
        join public.words w on w.id = p.word_id
        join public.room_lists t on t.list_id = w.list_id and t.room_id = p_room
        where p.room_id = p_room));
    end if;
  end if;

  -- created_at is the real moment of the deal, so it's always later than the words it could draw.
  insert into public.games (room_id, mode, phase, imposter_count, game_master_id, starter_id, steal_enabled, created_at)
  select p_room,
         case when v_gm is null then 'normal' else 'game_master' end,
         case when v_gm is null then 'clues' else 'awaiting_word' end,
         v_imposters, v_gm,
         (select x from unnest(v_shuffled) as x order by gen_random_uuid() limit 1),
         r.steal_enabled, clock_timestamp()
  from public.rooms r where r.id = p_room
  returning id into v_game;

  -- In lobby order, never in shuffled order: phones can read this table, and the
  -- shuffled order starts with the imposters.
  insert into public.game_players (game_id, member_id)
  select v_game, m.id from public.room_members m
  where m.id = any (v_shuffled)
  order by m.lobby_joined_at, m.id;

  insert into public.game_secrets (game_id, word_id, secret_text, imposter_ids)
  values (v_game, v_word.id, v_word.text, v_shuffled[1:v_imposters]);

  if v_gm is null then
    perform private.scratch_off(p_room, v_game, v_word.normalized);
  end if;
  return jsonb_build_object('status', 'ok', 'game_id', v_game);
end
$$;

-- Tells the game master, before they deal, whether their word is on a list or was played here.
create function public.check_secret(p_game uuid, p_text text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  g public.games;
  v_key text := private.normalize_word(coalesce(p_text, ''));
  f record;
begin
  select * into g from public.games x where x.id = p_game;
  if private.my_member(g.room_id) is distinct from g.game_master_id then
    raise exception 'Only the game master can do that.' using errcode = '42501';
  end if;
  if g.phase <> 'awaiting_word' then
    return private.moved_on(g);
  end if;
  if v_key = '' then
    return jsonb_build_object('status', 'empty');
  end if;
  select * into f from private.find_word(g.room_id, v_key);
  if f.word_id is null then
    return jsonb_build_object('status', 'new');
  end if;
  return jsonb_build_object('status', case when f.played then 'played' else 'on_list' end, 'list', f.list_name);
end
$$;

-- The game master's word. On a list: scratched off. New: added to the room's own list, as played.
create function public.set_secret(p_game uuid, p_text text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g      public.games := private.open_game(p_game);
  v_me   uuid := private.my_member(g.room_id);
  v_key  text := private.normalize_word(coalesce(p_text, ''));
  v_text text;
  v_word uuid;
  v_own  uuid;
  f      record;
begin
  if v_me is distinct from g.game_master_id then
    raise exception 'Only the game master can do that.' using errcode = '42501';
  end if;
  if g.phase <> 'awaiting_word' then
    return private.moved_on(g);
  end if;
  if v_key = '' then
    return jsonb_build_object('status', 'empty');
  end if;
  v_text := private.tidy(p_text, 60, 'The secret');

  select * into f from private.find_word(g.room_id, v_key);
  if f.word_id is not null then
    v_word := f.word_id;
    v_text := f.word_text;  -- the list's spelling
  else
    select l.id into v_own from public.word_lists l where l.room_id = g.room_id order by l.created_at limit 1;
    if v_own is null then
      insert into public.word_lists (room_id, name) values (g.room_id, 'Inside jokes') returning id into v_own;
    end if;
    insert into public.words (list_id, text, added_by, created_at)
    values (v_own, v_text, v_me, clock_timestamp()) returning id into v_word;
  end if;

  perform private.scratch_off(g.room_id, g.id, v_key);
  update public.game_secrets set word_id = v_word, secret_text = v_text where game_id = g.id;
  update public.games set phase = 'clues' where id = g.id;
  return jsonb_build_object('status', 'ok', 'list', f.list_name);
end
$$;

-- Your card, and only yours.
create function public.my_card(p_game uuid, p_show_imposters boolean default false)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  g    public.games;
  s    public.game_secrets;
  v_me uuid;
begin
  select * into g from public.games x where x.id = p_game;
  v_me := private.my_member(g.room_id);
  select * into s from public.game_secrets x where x.game_id = g.id;

  if v_me = g.game_master_id then
    return jsonb_build_object('role', 'game_master', 'word', s.secret_text,
        'list', (select l.name from public.words w join public.word_lists l on l.id = w.list_id where w.id = s.word_id))
      || case when p_show_imposters then jsonb_build_object('imposters', to_jsonb(s.imposter_ids)) else '{}' end;
  elsif not exists (select 1 from public.game_players p where p.game_id = g.id and p.member_id = v_me) then
    return jsonb_build_object('role', 'not_playing');
  elsif s.secret_text is null then
    return jsonb_build_object('role', 'waiting');  -- the game master is still typing
  elsif v_me = any (s.imposter_ids) then
    return jsonb_build_object('role', 'imposter');
  else
    return jsonb_build_object('role', 'crew', 'word', s.secret_text);
  end if;
end
$$;

-- Someone said the secret as their clue: the imposters win. Only during the clue laps.
create function public.word_said(p_game uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g public.games := private.open_game(p_game);
begin
  if g.phase <> 'clues' then
    return private.moved_on(g);
  end if;
  perform private.finish_game(g.id, 'word_said');
  return jsonb_build_object('status', 'ok');
end
$$;

create function public.open_vote(p_game uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g public.games := private.open_game(p_game);
begin
  if g.phase <> 'clues' then
    return private.moved_on(g);
  end if;
  update public.games set phase = 'voting', vote_number = 1, vote_attempt = 1 where id = g.id;
  return jsonb_build_object('status', 'ok');
end
$$;

-- The vote functions say which vote they mean, so a late tap can't count in the next one.

-- Your pick. Send no name to take it back. If you were marked away by mistake, picking undoes that.
create function public.pick(p_game uuid, p_vote int, p_attempt int, p_target uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g      public.games := private.open_game(p_game);
  v_me   uuid := private.my_member(g.room_id);
  v_mine public.votes;
begin
  if g.phase <> 'voting' or g.vote_number <> p_vote or g.vote_attempt <> p_attempt then
    return private.moved_on(g);
  end if;
  if not exists (select 1 from public.game_players p where p.game_id = g.id and p.member_id = v_me) then
    raise exception 'Only players can vote.' using errcode = '42501';
  end if;
  select * into v_mine from public.votes v
  where v.game_id = g.id and v.vote_number = p_vote and v.attempt = p_attempt and v.voter_id = v_me;
  if v_mine.locked_at is not null and v_mine.target_id is not null then
    return jsonb_build_object('status', 'locked');
  end if;

  if p_target is null then
    delete from public.votes v
     where v.game_id = g.id and v.vote_number = p_vote and v.attempt = p_attempt and v.voter_id = v_me;
    return jsonb_build_object('status', 'ok');
  end if;
  if p_target = v_me then
    raise exception 'You can''t vote for yourself.';
  end if;
  if not exists (
    select 1 from public.game_players p
    where p.game_id = g.id and p.member_id = p_target and p.voted_out_in is null
      and (g.vote_candidates is null or p.member_id = any (g.vote_candidates))
  ) then
    raise exception 'You can''t vote for that person in this vote.';
  end if;

  insert into public.votes (game_id, vote_number, attempt, voter_id, target_id)
  values (g.id, p_vote, p_attempt, v_me, p_target)
  on conflict (game_id, vote_number, attempt, voter_id)
  do update set target_id = excluded.target_id, locked_at = null, updated_at = now();
  return jsonb_build_object('status', 'ok');
end
$$;

-- Lock it in. The last one in counts the vote.
create function public.lock_in(p_game uuid, p_vote int, p_attempt int)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g    public.games := private.open_game(p_game);
  v_me uuid := private.my_member(g.room_id);
begin
  if g.phase <> 'voting' or g.vote_number <> p_vote or g.vote_attempt <> p_attempt then
    return private.moved_on(g);
  end if;
  update public.votes v set locked_at = coalesce(v.locked_at, now()), updated_at = now()
   where v.game_id = g.id and v.vote_number = p_vote and v.attempt = p_attempt
     and v.voter_id = v_me and v.target_id is not null;
  if not found then
    return jsonb_build_object('status', 'no_pick');
  end if;
  perform private.count_votes(g.id);
  return jsonb_build_object('status', 'ok');
end
$$;

-- Someone has left: they count as locked in with no pick, for this vote.
create function public.mark_away(p_game uuid, p_vote int, p_attempt int, p_member uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g public.games := private.open_game(p_game);
begin
  if g.phase <> 'voting' or g.vote_number <> p_vote or g.vote_attempt <> p_attempt then
    return private.moved_on(g);
  end if;
  if not exists (select 1 from public.game_players p where p.game_id = g.id and p.member_id = p_member) then
    raise exception 'They''re not in this game.';
  end if;
  insert into public.votes as v (game_id, vote_number, attempt, voter_id, target_id, locked_at)
  values (g.id, p_vote, p_attempt, p_member, null, now())
  on conflict (game_id, vote_number, attempt, voter_id)
  do update set target_id = null, locked_at = now(), updated_at = now() where v.locked_at is null;
  if not found then
    return jsonb_build_object('status', 'locked');  -- they've already voted
  end if;
  perform private.count_votes(g.id);
  return jsonb_build_object('status', 'ok');
end
$$;

-- A crew player's call on a caught imposter's guess. One right guess wins it for the imposters.
create function public.judge_steal(p_game uuid, p_member uuid, p_right boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g    public.games := private.open_game(p_game);
  v_me uuid := private.my_member(g.room_id);
begin
  if g.phase <> 'steal' then
    return private.moved_on(g);
  end if;
  if v_me = any (g.revealed_imposters)
     or not exists (select 1 from public.game_players p where p.game_id = g.id and p.member_id = v_me) then
    raise exception 'Only the crew can judge the guess.' using errcode = '42501';
  end if;
  update public.game_players p set steal_result = case when p_right then 'right' else 'wrong' end
   where p.game_id = g.id and p.member_id = p_member and p.steal_result is null
     and p.voted_out_in is not null and p.member_id = any (g.revealed_imposters);
  if not found then
    return private.moved_on(g);  -- already judged on another phone
  end if;
  if p_right or not exists (
    select 1 from public.game_players p
    where p.game_id = g.id and p.voted_out_in is not null and p.steal_result is null
      and p.member_id = any (g.revealed_imposters)
  ) then
    perform private.finish_game(g.id, 'vote');
  end if;
  return jsonb_build_object('status', 'ok');
end
$$;

-- Tapped the wrong one? Takes the call back, until the next game is dealt.
create function public.undo_steal(p_game uuid, p_member uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g    public.games := private.open_game(p_game);
  v_me uuid := private.my_member(g.room_id);
begin
  if g.phase not in ('steal', 'finished')
     or exists (select 1 from public.games n where n.room_id = g.room_id and n.created_at > g.created_at) then
    return private.moved_on(g);
  end if;
  if v_me = any (g.revealed_imposters)
     or not exists (select 1 from public.game_players p where p.game_id = g.id and p.member_id = v_me) then
    raise exception 'Only the crew can judge the guess.' using errcode = '42501';
  end if;
  update public.game_players p set steal_result = null
   where p.game_id = g.id and p.member_id = p_member and p.steal_result is not null;
  if not found then
    return private.moved_on(g);
  end if;
  update public.games set phase = 'steal', revealed_word = null, finished_at = null where id = g.id;
  return jsonb_build_object('status', 'ok');
end
$$;

-- Drops a stuck game, with no result. Its word stays scratched off.
create function public.abandon_game(p_game uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g public.games := private.open_game(p_game);
begin
  if g.phase in ('finished', 'abandoned') then
    return private.moved_on(g);
  end if;
  update public.games set phase = 'abandoned', finished_at = now() where id = g.id;
  return jsonb_build_object('status', 'ok');
end
$$;


-- ------------------------------------------------------------------ who can call what

-- Helpers are for these functions only. The four the reading rules use keep their own grant.
revoke execute on all functions in schema private from public;

-- The game functions are for signed-in phones only.
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
