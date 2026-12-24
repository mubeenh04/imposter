-- The game master votes too. Nobody can vote for them: only the players dealt in can be picked.
-- Looking at who the imposters are costs the game master their vote in that game.

alter table public.games add column game_master_saw boolean not null default false;

-- A vote used to have to come from a player. Now it comes from anyone in the room, and pick() says who.
alter table public.votes
  drop constraint votes_game_id_voter_id_fkey,
  add constraint votes_game_id_fkey foreign key (game_id) references public.games (id) on delete cascade,
  add constraint votes_voter_id_fkey foreign key (voter_id) references public.room_members (id) on delete cascade;
create index votes_voter_idx on public.votes (voter_id);

-- Who votes: every player, and the game master unless they've seen the imposters.
create function private.voters(g public.games)
returns setof uuid
language sql stable set search_path = ''
as $$
  select p.member_id from public.game_players p where p.game_id = g.id
  union all
  select g.game_master_id where g.game_master_id is not null and not g.game_master_saw
$$;
revoke execute on function private.voters(public.games) from public;

-- The four functions below are as they were, except for who votes.

create or replace function private.count_votes(p_game uuid)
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
    select 1 from private.voters(g) x
    where not exists (
      select 1 from public.votes v
      where v.game_id = g.id and v.vote_number = g.vote_number and v.attempt = g.vote_attempt
        and v.voter_id = x and v.locked_at is not null)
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

create or replace function public.pick(p_game uuid, p_vote int, p_attempt int, p_target uuid)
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
  if v_me not in (select private.voters(g)) then
    raise exception 'You can''t vote in this game.' using errcode = '42501';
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

create or replace function public.mark_away(p_game uuid, p_vote int, p_attempt int, p_member uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g public.games := private.open_game(p_game);
begin
  if g.phase <> 'voting' or g.vote_number <> p_vote or g.vote_attempt <> p_attempt then
    return private.moved_on(g);
  end if;
  if p_member is null or p_member not in (select private.voters(g)) then
    raise exception 'They''re not voting in this game.';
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

-- Your card, and only yours.
create or replace function public.my_card(p_game uuid, p_show_imposters boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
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
    if p_show_imposters and not g.game_master_saw and g.phase in ('awaiting_word', 'clues', 'voting') then
      -- They'll know the answer, so they're out of the vote. A vote they already locked in still counts.
      g := private.open_game(g.id);
      update public.games set game_master_saw = true where id = g.id;
      delete from public.votes v where v.game_id = g.id and v.voter_id = v_me and v.locked_at is null;
      perform private.count_votes(g.id);  -- everyone else may already be locked in
    end if;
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
