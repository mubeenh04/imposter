-- The Mafia game (https://github.com/mubeenh04/mafia) shares this project's rooms and names, so the
-- check against hopping onto a friend's name in the middle of a game has to know about Mafia games
-- too. The parts about Imposter are exactly as they were. Mafia's repository has the same change.
--
-- It needs Mafia's tables. Without them this does nothing, and Imposter keeps its own check.
do $do$
begin
  if to_regclass('public.mafia_players') is null then
    return;
  end if;
  execute $sql$
create or replace function private.free_other_name(p_room uuid, p_phone uuid, p_keep uuid)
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
     or exists (select 1 from public.games g where g.id = v_live and g.game_master_id = v_other)
     or exists (select 1 from public.mafia_players p where p.game_id = private.mafia_live(p_room) and p.member_id = v_other) then
    return false;
  end if;
  update public.room_members
     set user_id = null, in_lobby = false, is_game_master = false, lobby_joined_at = null
   where id = v_other;
  update public.mafia_people set in_lobby = false where member_id = v_other and in_lobby;
  return true;
end
$$
$sql$;
end
$do$;
