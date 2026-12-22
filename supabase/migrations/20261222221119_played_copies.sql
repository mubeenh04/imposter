-- A word that lands on a list as a copy, a move or a fresh typing keeps its history: any room
-- that has already played the same word, and can see that list, has it scratched off there too.
-- Without this, copying a played word to another list would let it come up a second time.
create function private.carry_played()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.played_words (room_id, word_id, game_id, played_at)
  select distinct on (p.room_id) p.room_id, new.id, p.game_id, p.played_at
  from public.words w
  join public.played_words p on p.word_id = w.id
  join public.word_lists l on l.id = new.list_id
  where w.normalized = new.normalized and w.id <> new.id
    and (l.room_id is null or l.room_id = p.room_id)
  order by p.room_id, p.played_at desc
  on conflict do nothing;
  return null;
end
$$;
revoke execute on function private.carry_played() from public;

create trigger words_carry_played
  after insert or update of list_id, text on public.words
  for each row execute function private.carry_played();
