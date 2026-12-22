-- Veto: a player who doesn't know the word can throw it out before the vote.
-- The deal is dropped and everyone gets a new one: new word, new imposters, new starter.

-- Who vetoed the word, set on the game that was dropped. Phones in the room read it to
-- say "Priya vetoed the word". Null = the game wasn't vetoed.
alter table public.games
  add column vetoed_by uuid references public.room_members (id) on delete set null,
  add constraint vetoed_games_are_dropped check (vetoed_by is null or phase = 'abandoned');

-- Answers:
--   ok        the word is out. "next" is what deal() answered: ok with the new game_id, or
--             out_of_words / not_enough_players, which sends everyone back to the lobby.
--   no_word   you're the imposter, so there's nothing to veto. Only your phone hears this.
--   moved_on  too late: someone else vetoed first, the vote opened or the game ended.
-- The vetoed word stays scratched off, so it doesn't come straight back.
create function public.veto_word(p_game uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  g    public.games := private.open_game(p_game);
  v_me uuid := private.my_member(g.room_id);
begin
  if not exists (select 1 from public.game_players p where p.game_id = g.id and p.member_id = v_me) then
    raise exception 'Only someone playing this game can veto the word.' using errcode = '42501';
  end if;
  if g.phase <> 'clues' then
    return private.moved_on(g);
  end if;
  if exists (select 1 from public.game_secrets s where s.game_id = g.id and v_me = any (s.imposter_ids)) then
    return jsonb_build_object('status', 'no_word');
  end if;

  update public.games set phase = 'abandoned', vetoed_by = v_me, finished_at = now() where id = g.id;
  return jsonb_build_object('status', 'ok', 'next', public.deal(g.room_id));
end
$$;

revoke execute on function public.veto_word(uuid) from public, anon;
grant execute on function public.veto_word(uuid) to authenticated;
