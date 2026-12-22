-- Imposter: database schema
-- Agreed design, updated 2026-12-22. Target: Supabase Postgres.
--
-- How it fits together
-- * Every phone signs in with Supabase's anonymous sign-in, so each phone has an id
--   (auth.uid()) without anyone making an account. The admin signs in with Google.
-- * Phones READ through row-level security: a phone sees a room only after it has
--   claimed a name in that room.
-- * Phones never WRITE to tables directly. Every change goes through a game function
--   (next migration) that checks the house rules and runs as the database owner.
-- * The secret word and the imposters sit in game_secrets, which no phone can read.
--   Each phone asks my_card() for its own card; the answers are copied into games
--   when the game reveals them.

create extension if not exists unaccent with schema extensions;

create schema if not exists private;  -- helper functions; not exposed through the API


-- One spelling for comparing words: lower case, no accents, letters and digits only.
-- 'Beyoncé' = 'beyonce', and 'Spider-Man' = 'spider man' = 'spiderman'.
create function private.normalize_word(t text)
returns text
language sql
immutable
strict
parallel safe
set search_path = ''
as $$
  select regexp_replace(
           lower(extensions.unaccent('extensions.unaccent'::regdictionary, t)),
           '[^a-z0-9]+', '', 'g')
$$;


-- ------------------------------------------------------------------ rooms and people

create table public.rooms (
  id               uuid primary key default gen_random_uuid(),
  code             text not null unique check (code ~ '^[a-z0-9]{3,40}$'),  -- picked when the room starts, then admin only; also ends the room's link
  name             text not null check (char_length(btrim(name)) between 1 and 40),
  steal_enabled    boolean not null default false,
  created_by       uuid references auth.users (id) on delete set null,
  created_at       timestamptz not null default now(),
  last_activity_at timestamptz not null default now()   -- drives the 12-hour lobby clear
);

-- The room's regulars. A name is claimed by one phone at a time.
create table public.room_members (
  id              uuid primary key default gen_random_uuid(),
  room_id         uuid not null references public.rooms (id) on delete cascade,
  display_name    text not null check (char_length(btrim(display_name)) between 1 and 30),
  user_id         uuid references auth.users (id) on delete set null,  -- the phone using this name
  in_lobby        boolean not null default false,                      -- in tonight's games
  is_game_master  boolean not null default false,
  lobby_joined_at timestamptz,
  created_at      timestamptz not null default now(),
  constraint game_master_in_lobby check (in_lobby or not is_game_master)
);
create unique index room_members_name_key   on public.room_members (room_id, lower(btrim(display_name)));
create unique index room_members_phone_key  on public.room_members (room_id, user_id) where user_id is not null;
create unique index room_members_one_gm_key on public.room_members (room_id) where is_game_master;
create index room_members_user_idx on public.room_members (user_id);

-- Your Google account, added by hand after you first sign in. No personal data in this file.
create table public.admins (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);


-- ------------------------------------------------------------------ word lists

create table public.word_lists (
  id         uuid primary key default gen_random_uuid(),
  room_id    uuid references public.rooms (id) on delete cascade,  -- null = shared list
  name       text not null check (char_length(btrim(name)) between 1 and 40),
  created_at timestamptz not null default now()
);
create unique index word_lists_shared_name_key on public.word_lists (lower(btrim(name))) where room_id is null;
create unique index word_lists_room_name_key   on public.word_lists (room_id, lower(btrim(name))) where room_id is not null;

create table public.words (
  id         uuid primary key default gen_random_uuid(),
  list_id    uuid not null references public.word_lists (id) on delete cascade,
  text       text not null check (char_length(btrim(text)) between 1 and 60),
  normalized text generated always as (private.normalize_word(text)) stored,
  added_by   uuid references public.room_members (id) on delete set null,
  created_at timestamptz not null default now(),
  constraint words_need_letters check (private.normalize_word(text) <> ''),
  constraint words_once_per_list unique (list_id, normalized)
);
create index words_normalized_idx on public.words (normalized);

-- The lists each room has ticked.
create table public.room_lists (
  room_id uuid not null references public.rooms (id) on delete cascade,
  list_id uuid not null references public.word_lists (id) on delete cascade,
  primary key (room_id, list_id)
);
create index room_lists_list_idx on public.room_lists (list_id);


-- ------------------------------------------------------------------ games

create table public.games (
  id                 uuid primary key default gen_random_uuid(),
  room_id            uuid not null references public.rooms (id) on delete cascade,
  mode               text not null check (mode in ('normal', 'game_master')),
  phase              text not null check (phase in ('awaiting_word', 'clues', 'voting', 'steal', 'finished', 'abandoned')),
  imposter_count     smallint not null check (imposter_count in (1, 2)),
  game_master_id     uuid references public.room_members (id) on delete set null,
  starter_id         uuid references public.room_members (id) on delete set null,  -- gives the first clue
  steal_enabled      boolean not null,     -- the room's setting when the game was dealt
  vote_number        smallint check (vote_number in (1, 2)),
  vote_attempt       smallint check (vote_attempt >= 1),
  vote_candidates    uuid[],   -- null = every player not yet voted out; on a revote, the tied players
  ended_by           text check (ended_by in ('word_said', 'vote')),
  revealed_imposters uuid[],   -- copied from game_secrets at the reveal
  revealed_word      text,     -- copied from game_secrets when the game finishes
  created_at         timestamptz not null default now(),
  finished_at        timestamptz,
  constraint game_master_only_in_gm_mode check (mode = 'game_master' or game_master_id is null)
);
create unique index games_one_live_per_room on public.games (room_id) where phase not in ('finished', 'abandoned');
create index games_room_idx on public.games (room_id, created_at desc);

-- Who was dealt in: the lobby when the game started, minus the game master.
create table public.game_players (
  game_id      uuid not null references public.games (id) on delete cascade,
  member_id    uuid not null references public.room_members (id) on delete cascade,
  voted_out_in smallint check (voted_out_in in (1, 2)),
  steal_result text check (steal_result in ('right', 'wrong')),
  primary key (game_id, member_id)
);
create index game_players_member_idx on public.game_players (member_id);

-- The secret word and the imposters. No policies below: no phone can read this table.
create table public.game_secrets (
  game_id      uuid primary key references public.games (id) on delete cascade,
  word_id      uuid references public.words (id) on delete set null,
  secret_text  text,            -- null while the game master is still typing it
  imposter_ids uuid[] not null
);

-- One row per player per ballot. Picks change freely until locked_at is set.
create table public.votes (
  game_id     uuid not null,
  vote_number smallint not null check (vote_number in (1, 2)),
  attempt     smallint not null check (attempt >= 1),   -- 2, 3 ... are revotes after ties
  voter_id    uuid not null,
  target_id   uuid,             -- null and locked = marked away
  locked_at   timestamptz,
  updated_at  timestamptz not null default now(),
  primary key (game_id, vote_number, attempt, voter_id),
  foreign key (game_id, voter_id)  references public.game_players (game_id, member_id) on delete cascade,
  foreign key (game_id, target_id) references public.game_players (game_id, member_id) on delete cascade,
  constraint no_voting_for_yourself check (target_id is distinct from voter_id),
  constraint pick_or_marked_away check (target_id is not null or locked_at is not null)
);

-- The scratched-off pile, per room. "Put the played words back" deletes a room's rows.
create table public.played_words (
  room_id   uuid not null references public.rooms (id) on delete cascade,
  word_id   uuid not null references public.words (id) on delete cascade,
  game_id   uuid references public.games (id) on delete set null,
  played_at timestamptz not null default now(),
  primary key (room_id, word_id)
);
create index played_words_word_idx on public.played_words (word_id);
create index played_words_game_idx on public.played_words (game_id);


-- ------------------------------------------------------------------ rules the tables enforce

-- A room can only tick shared lists and its own lists.
create function private.check_room_list()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.word_lists l
    where l.id = new.list_id and (l.room_id is null or l.room_id = new.room_id)
  ) then
    raise exception 'A room can only use shared lists and its own lists';
  end if;
  return new;
end
$$;

create trigger room_lists_own_or_shared
  before insert or update on public.room_lists
  for each row execute function private.check_room_list();


-- ------------------------------------------------------------------ who can read what

create function private.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.admins a where a.user_id = (select auth.uid()))
$$;

create function private.is_room_member(p_room_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.room_members m
    where m.room_id = p_room_id and m.user_id = (select auth.uid())
  )
$$;

create function private.can_see_game(p_game_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.games g
    join public.room_members m on m.room_id = g.room_id
    where g.id = p_game_id and m.user_id = (select auth.uid())
  )
$$;

revoke all on schema private from public;
grant usage on schema private to authenticated;
revoke execute on all functions in schema private from public;
grant execute on function
  private.normalize_word(text), private.is_admin(),
  private.is_room_member(uuid), private.can_see_game(uuid)
  to authenticated;

alter table public.rooms        enable row level security;
alter table public.room_members enable row level security;
alter table public.admins       enable row level security;
alter table public.word_lists   enable row level security;
alter table public.words        enable row level security;
alter table public.room_lists   enable row level security;
alter table public.games        enable row level security;
alter table public.game_players enable row level security;
alter table public.game_secrets enable row level security;
alter table public.votes        enable row level security;
alter table public.played_words enable row level security;

-- Phones that have claimed a name in a room can read that room's tables.
-- The admin can read everything except game_secrets.
create policy rooms_read on public.rooms for select to authenticated
  using (private.is_room_member(id) or private.is_admin());
-- Changing a room's code is the admin's job, so there is no game function for it.
create policy rooms_admin_update on public.rooms for update to authenticated
  using (private.is_admin()) with check (private.is_admin());
create policy rooms_admin_delete on public.rooms for delete to authenticated
  using (private.is_admin());

create policy members_read on public.room_members for select to authenticated
  using (private.is_room_member(room_id) or private.is_admin());
create policy members_admin_update on public.room_members for update to authenticated
  using (private.is_admin()) with check (private.is_admin());
create policy members_admin_delete on public.room_members for delete to authenticated
  using (private.is_admin());

create policy admins_read_self on public.admins for select to authenticated
  using (user_id = (select auth.uid()));

-- List names are not secret: shared ones are visible to every phone, room ones to that room.
create policy lists_read on public.word_lists for select to authenticated
  using (room_id is null or private.is_room_member(room_id) or private.is_admin());
create policy lists_admin_write on public.word_lists for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- Blind lists: only the admin can see words. Phones add them through add_word().
create policy words_admin_all on public.words for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

create policy room_lists_read on public.room_lists for select to authenticated
  using (private.is_room_member(room_id) or private.is_admin());

-- Phones only ever see counts of what's left, through list_counts().
create policy played_admin_read on public.played_words for select to authenticated
  using (private.is_admin());

create policy games_read on public.games for select to authenticated
  using (private.is_room_member(room_id) or private.is_admin());

create policy players_read on public.game_players for select to authenticated
  using (private.can_see_game(game_id) or private.is_admin());

-- Open voting: everyone in the room watches the picks move.
create policy votes_read on public.votes for select to authenticated
  using (private.can_see_game(game_id) or private.is_admin());

-- game_secrets: row-level security on and no policies, on purpose.

-- Nothing works without signing in (anonymously or with Google).
revoke all on all tables in schema public from anon;


-- ------------------------------------------------------------------ live updates

alter publication supabase_realtime add table
  public.rooms, public.room_members, public.room_lists,
  public.games, public.game_players, public.votes;


-- ------------------------------------------------------------------ starter shared lists
-- Names only. The starter words (global hits for people born in the early 2000s)
-- come in a separate seed file.

insert into public.word_lists (name) values
  ('Films'), ('TV shows'), ('Music'), ('Celebrities & creators'),
  ('Sport'), ('Games'), ('Apps & brands'), ('Internet culture');
