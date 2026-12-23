// What this phone knows about the room, how it stays up to date, and what each button does.
// The screens only draw what's in `s`. The rules live in the database functions.
import { db, call, read, signIn, signedInAlready } from './api.js';
import { capital } from './helpers.js';

export const s = {
  splash: true,
  route: { page: 'home' },
  rooms: null,       // rooms this phone has joined
  room: null,        // { id, name, code, steal_enabled }
  me: null,          // this phone's member id in the room
  names: [],         // the room's names, for "Who are you?"
  nameNote: '',
  members: [],
  games: [],         // the newest two, newest first
  votes: [],         // every vote in the newest game
  number: null,      // "Game 4"
  card: null,        // what this phone was dealt
  counts: null,      // words left per list
  seeAll: false,     // the game master's "See everything"
  held: false,       // the card is being held
  connected: false,
  lost: null,        // 'not_found' when the code opens nothing
  sheet: null, toast: '', busy: new Set(), form: {},
};

let draw = () => {};
export const onUpdate = (fn) => { draw = fn; };
export const update = () => draw();

let toastTimer;
export function toast(text) {
  s.toast = text; update();
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { s.toast = ''; update(); }, 4500);
}

// Runs what a button does. A second tap waits for the first, and errors show at the bottom of the screen.
export async function act(name, fn) {
  if (s.busy.has(name)) return;
  s.busy.add(name); update();
  try { return await fn(); }
  catch (e) { toast(e.message); if (e.code === '42501') refresh('room', 'game'); }
  finally { s.busy.delete(name); update(); }
}

const remember = (key, value) => { try { localStorage.setItem('imposter-' + key, value); } catch { /* private mode */ } };
const recall = (key) => { try { return localStorage.getItem('imposter-' + key); } catch { return null; } };


// ------------------------------------------------------------------ handy questions

export const game = () => s.games[0] || null;
export const isLive = (g) => !!g && !['finished', 'abandoned'].includes(g.phase);
export const mine = () => s.members.find((m) => m.id === s.me) || null;
export const nameOf = (id) => s.members.find((m) => m.id === id)?.display_name || 'Someone';
export const inGame = (g, id = s.me) => !!g && g.players.some((p) => p.member_id === id);
export const isGameMaster = (g) => !!g && g.game_master_id === s.me;
export const lobby = () => s.members.filter((m) => m.in_lobby)
  .sort((a, b) => (a.lobby_joined_at + a.id < b.lobby_joined_at + b.id ? -1 : 1));
export const roomLink = () => location.href.replace(/#.*$/, '') + '#' + s.room.code;

// The players of a game, in the order the room lists them, with this phone's name first.
export function playersOf(g) {
  const order = s.members.map((m) => m.id);
  return g.players.map((p) => ({ ...p, id: p.member_id, name: nameOf(p.member_id), me: p.member_id === s.me }))
    .sort((a, b) => b.me - a.me || order.indexOf(a.id) - order.indexOf(b.id));
}
// Who votes: every player, and the game master unless they've looked at who the imposters are.
export function votersOf(g, votes = ballot(g)) {
  const id = g.game_master_id, players = playersOf(g);
  if (!id || (g.game_master_saw && !votes.some((v) => v.voter_id === id))) return players;
  return [...players, { id, name: nameOf(id), me: id === s.me, gm: true }];
}
export const ballot = (g, vote = g.vote_number, attempt = g.vote_attempt) =>
  s.votes.filter((v) => v.vote_number === vote && v.attempt === attempt);


// Which screen a room shows. The game decides; settings and adding words wait for the lobby.
export function roomScreen() {
  const g = game();
  if (isLive(g) && isGameMaster(g)) return { awaiting_word: 'gmSecret', voting: g.game_master_saw ? 'gmWatch' : 'vote', steal: 'steal' }[g.phase] || 'gmWatch';
  if (isLive(g) && inGame(g)) return { awaiting_word: 'waiting', clues: 'card', voting: 'vote', steal: 'steal' }[g.phase];
  if (['settings', 'add', 'ready', 'names'].includes(s.route.sub)) return s.route.sub;
  if (g?.phase === 'finished' && (inGame(g) || isGameMaster(g)) && recall('seen') !== g.id
      && (s.sawLive === g.id || Date.now() - new Date(g.finished_at) < 30 * 60e3)) {
    return g.players.some((p) => p.steal_result) && s.sawSteal !== g.id ? 'stolen' : 'result';
  }
  return 'lobby';
}
export function backToLobby() { remember('seen', game().id); update(); }

// Who vetoed the word before this one. The other phones get told, once. A veto deals again in
// the same moment; a later deal means everyone was already told in the lobby.
export function vetoBefore() {
  const [now, last] = s.games;
  const atOnce = last?.vetoed_by && new Date(now.created_at) - new Date(last.finished_at) < 500;
  return isLive(now) && atOnce ? { game: last.id, by: last.vetoed_by, mine: last.vetoed_by === s.me } : null;
}
export function vetoNews() {
  const v = vetoBefore();
  const wasIn = v && (inGame(s.games[1]) || isGameMaster(s.games[1]));
  return wasIn && !v.mine && !isGameMaster(game()) && recall('veto') !== v.game ? v : null;
}
export function gotVetoNews(v) { remember('veto', v.game); update(); }


// ------------------------------------------------------------------ keeping up to date

// refresh('game') re-reads one part, refresh() everything. Calls that overlap share one trip.
const wanted = new Set();
let trip = null, again = null;
export async function refresh(...parts) {
  if (!s.room || !s.me) return;      // nothing to read yet, or no longer
  (parts.length ? parts : ['room', 'members', 'game', 'votes']).forEach((p) => wanted.add(p));
  trip ??= (async () => {
    try {
      while (wanted.size && s.room && s.me) {
        const now = [...wanted]; wanted.clear();
        await Promise.all(now.map((p) => loaders[p](s.room.id)));
        update();
      }
      s.offline = false;
    } catch (e) {
      s.offline = !!s.me;
      if (!document.hidden) { clearTimeout(again); again = setTimeout(refresh, 2000); }
    } finally { wanted.clear(); trip = null; update(); }
  })();
  return trip;
}

const loaders = {
  async room(id) {
    const room = await read(db.from('rooms').select('id, name, code, steal_enabled').eq('id', id).maybeSingle());
    if (s.room?.id !== id) return;
    if (!room) return lostMyName();
    const moved = room.code !== s.room.code;
    if (moved) {      // the admin changed the code; this phone stays in
      const sub = s.route.sub ? '/' + s.route.sub : '';
      s.route.code = room.code;
      history.replaceState(null, '', '#' + room.code + sub);
    }
    s.room = room;
    if (moved) update();
  },
  async members(id) {
    const rows = await read(db.from('room_members')
      .select('id, display_name, in_lobby, is_game_master, lobby_joined_at').eq('room_id', id).order('created_at').order('id'));
    if (s.room?.id === id) s.members = rows;
  },
  async game(id) {
    const rows = await read(db.from('games').select('*, players:game_players(member_id, voted_out_in, steal_result)')
      .eq('room_id', id).order('created_at', { ascending: false }).limit(2));
    if (s.room?.id !== id) return;
    const was = game(), now = rows[0] || null;
    const moved = was?.id !== now?.id || was?.phase !== now?.phase;
    if (isLive(now)) s.sawLive = now.id;
    if (now?.phase === 'awaiting_word' && rows[1]?.vetoed_by) remember('veto', rows[1].id);   // that screen says who vetoed
    if (moved && isLive(was) && was.id === now.id && now.phase === 'abandoned' && !now.vetoed_by && (inGame(was) || isGameMaster(was))) toast('That game was stopped.');
    if (moved) { s.held = false; if (s.sheet?.game) s.sheet = null; }
    if (was?.id !== now?.id) {
      if (isGameMaster(was)) s.lastWord = s.card?.word;
      s.card = null; s.votes = []; s.seeAll = false; s.number = null;
    }
    s.games = rows;
    const jobs = [];
    if (isLive(now) && (moved || !s.card)) jobs.push(loadCard(now));
    if (now && s.number === null) jobs.push(loadNumber(now));
    if (now && (moved || was.vote_attempt !== now.vote_attempt || was.vote_number !== now.vote_number)) jobs.push(loaders.votes(id));
    // New names may have arrived with the new game.
    if (now && now.players.some((p) => !s.members.some((m) => m.id === p.member_id))) jobs.push(loaders.members(id));
    await Promise.all(jobs);
  },
  async votes() {
    const g = game();
    if (!g || ['awaiting_word', 'clues', 'abandoned'].includes(g.phase)) return;
    const before = voteChanges, unsaved = picking;
    const rows = await read(db.from('votes').select('vote_number, attempt, voter_id, target_id, locked_at').eq('game_id', g.id));
    if (game()?.id !== g.id || unsaved || picking) return;   // a pick asks again once it's saved
    if (before === voteChanges) s.votes = rows;
    else wanted.add('votes');                                // a vote came in meanwhile, so this answer may be old
  },
  async counts(id) { const c = await call('list_counts', { p_room: id }); if (s.room?.id === id) s.counts = c; },
};

async function loadCard(g) {
  const card = await call('my_card', { p_game: g.id, p_show_imposters: s.seeAll });
  if (game()?.id === g.id) s.card = card;
}
async function loadNumber(g) {
  const tonight = new Date(new Date(g.created_at) - 12 * 3600e3).toISOString();
  const n = await read(db.from('games').select('id', { count: 'exact', head: true }).eq('room_id', g.room_id)
    .is('vetoed_by', null).gte('created_at', tonight).lte('created_at', g.created_at));
  if (game()?.id === g.id) s.number = n;
}

// Live updates: the database tells every phone in the room when something changes.
let channel = null, waiting = null;
const soon = (...parts) => {
  parts.forEach((p) => wanted.add(p));
  clearTimeout(waiting);
  waiting = setTimeout(() => refresh(...parts), 40);
};
function listen() {
  stopListening();
  const id = s.room.id, on = (table, filter, event = '*') => ({ event, schema: 'public', table, ...(filter && { filter }) });
  const mineNow = db.channel('room-' + id + '-' + Date.now());
  channel = mineNow
    .on('postgres_changes', on('rooms', 'id=eq.' + id), () => soon('room'))
    .on('postgres_changes', on('room_members', 'room_id=eq.' + id), () => soon('members'))
    .on('postgres_changes', on('room_lists', 'room_id=eq.' + id), () => { if (roomScreen() === 'settings') soon('counts'); })
    .on('postgres_changes', on('games', 'room_id=eq.' + id), () => soon('game'))
    .on('postgres_changes', on('game_players', null, 'UPDATE'), () => soon('game'))
    .on('postgres_changes', on('votes'), voteChanged)
    .on('system', {}, (m) => { if (m.status === 'ok') refresh(); })
    .subscribe((status) => {
      if (channel !== mineNow) return;
      s.connected = status === 'SUBSCRIBED';
      if (s.connected) refresh();
      update();
    });
}
function stopListening() {
  if (channel) db.removeChannel(channel);
  channel = null; s.connected = false;
}

function voteChanged({ eventType, new: row, old }) {
  const g = game(), v = eventType === 'DELETE' ? old : row;
  if (!g || v.game_id !== g.id) return;
  if (v.voter_id === s.me && picking) return;   // this phone's own taps are already on screen
  putVote(v, eventType === 'DELETE');
  update();
}
let voteChanges = 0;
function putVote(v, gone = false) {
  voteChanges += 1;
  s.votes = s.votes.filter((x) => !(x.vote_number === v.vote_number && x.attempt === v.attempt && x.voter_id === v.voter_id));
  if (!gone) s.votes.push(v);
}

// Phones sleep and lose signal, so also check now and then, and whenever the phone wakes up.
let ticks = 0, hiddenAt = 0;
setInterval(() => {
  if (document.hidden || !s.room) return;
  ticks += 1;
  if (!s.me) { if (ticks % 8 === 0 && s.route.code) readNames().catch(() => {}); return; }
  if (ticks % (s.connected && !s.offline ? 15 : 4) === 0) refresh();
}, 1000);
document.addEventListener('visibilitychange', () => {
  s.held = false;
  if (document.hidden) { hiddenAt = Date.now(); return update(); }
  if (!s.room || !s.me) return;
  refresh();
  if (!s.connected || Date.now() - hiddenAt > 20e3) listen();
});
window.addEventListener('offline', () => { s.offline = true; update(); });
window.addEventListener('online', () => { if (s.room && s.me) { refresh(); listen(); } });
window.addEventListener('pageshow', (e) => { if (e.persisted && s.room && s.me) { refresh(); listen(); } });


// ------------------------------------------------------------------ getting into a room

export async function loadRooms() {
  s.rooms = (await signedInAlready()) ? await call('my_rooms') : [];
  update();
}

export function leaveRoomScreen() {
  stopListening();
  Object.assign(s, { room: null, me: null, names: [], members: [], games: [], votes: [], card: null, counts: null, number: null, lost: null, nameNote: '', sheet: null, held: false });
}

export async function openRoom(code) {
  if (s.room?.code === code && s.me) return;
  leaveRoomScreen();
  try {
    const r = await call('open_room', { p_code: code });
    if (s.route.code !== code) return;
    if (r.status !== 'ok') { s.lost = 'not_found'; return; }
    s.room = { id: r.room_id, name: r.name, code: r.code };
    s.names = r.names;
    if (r.me) await enter(r.me);
  } catch (e) { s.lost = e.message; }
  finally { update(); }
}
async function enter(member) {
  s.me = member; s.nameNote = '';
  await refresh();
  listen();
  if (mine() && !mine().in_lobby) await joinLobby();
  if (['settings', 'add'].includes(s.route.sub)) refresh('counts');
}
async function readNames() {
  const r = await call('open_room', { p_code: s.room.code });
  if (r.status !== 'ok') { leaveRoomScreen(); s.lost = 'not_found'; } else s.names = r.names;
  update();
}
// This name was tapped on another phone, or the admin removed it or the room.
function lostMyName() {
  stopListening();
  s.me = null; s.sheet = null; s.games = []; s.card = null; s.offline = false;
  s.nameNote = 'Your name was taken over on another phone, or removed by the admin. Tap it to take it back.';
  return readNames().catch(() => {});
}

export const claimName = (member) => act('name', async () => {
  const r = await call('claim_name', { p_member: member });
  s.sheet = null;
  if (r.status === 'game_running') return toast("You're in a game under another name. Finish that one first.");
  if (r.status !== 'ok') { toast('That name has been removed.'); return readNames(); }
  location.replace('#' + s.room.code);
  await enter(r.member_id);
});
export const addMe = (name) => act('name', async () => {
  if (!name.trim()) return toast('Type your name first.');
  const r = await call('add_me', { p_room: s.room.id, p_name: name });
  if (r.status === 'taken') return toast(`${name.trim()} is already on the list. Tap it, or use another name.`);
  if (r.status === 'game_running') return toast("You're in a game under another name. Finish that one first.");
  if (r.status !== 'ok') return readNames();
  location.replace('#' + s.room.code);
  await enter(r.member_id);
});
export const showNames = () => act('names', async () => { s.sheet = null; await readNames(); location.hash = '#' + s.room.code + '/names'; });

export async function codeIsFree(code) { return (await call('open_room', { p_code: code })).status === 'not_found'; }
export const findRoom = (code) => call('open_room', { p_code: code });
export const createRoom = (f, code) => act('create', async () => {
  const r = await call('create_room', { p_name: f.room, p_code: code, p_my_name: f.me });
  if (r.status === 'taken') { f.state = 'taken'; return; }
  location.hash = '#' + r.code + '/ready';
});


// ------------------------------------------------------------------ the lobby

export async function joinLobby() { await call('join_lobby', { p_room: s.room.id }); await refresh('members'); }
export const leaveLobby = () => act('leave', async () => { await call('leave_lobby', { p_room: s.room.id }); s.sheet = null; location.hash = ''; });
export const takeOut = (member) => act('out-' + member, async () => { await call('remove_from_lobby', { p_member: member }); await refresh('members'); });
export const rename = (f) => act('rename', async () => {
  const r = await call('rename_me', { p_room: s.room.id, p_name: f.draft });
  if (r.status === 'taken') { f.taken = f.draft.trim(); return; }
  s.sheet = null; await refresh('members');
});
export const setGameMaster = (on) => act('gm', async () => {
  mine().is_game_master = on; update();      // the switch moves at once, so nobody taps it twice
  try {
    const r = await call(on ? 'become_game_master' : 'stop_game_master', { p_room: s.room.id });
    if (r.status === 'taken') toast('Someone else just became the game master.');
    if (r.status === 'game_running') toast('A game is on. Change this once it ends.');
  } finally { await refresh('members'); }
});
export const setSteal = (on) => act('steal', async () => { await call('set_steal', { p_room: s.room.id, p_on: on }); await refresh('room'); });

let ticking = Promise.resolve();
export function tickList(id) {      // ticks show at once; the saves go one after the other
  const l = s.counts.lists.find((x) => x.list_id === id); l.ticked = !l.ticked; update();
  const lists = s.counts.lists.filter((x) => x.ticked).map((x) => x.list_id);
  ticking = ticking.then(() => call('set_room_lists', { p_room: s.room.id, p_lists: lists })).catch((e) => { toast(e.message); refresh('counts'); });
}
export const addWord = (f) => act('word', async () => {
  const list = s.counts.lists.find((l) => l.list_id === f.list);
  const r = await call('add_word', { p_room: s.room.id, p_list: f.list, p_text: capital(f.draft) });
  f.note = { status: r.status, list: r.list || list.name };
  if (r.status === 'added') { f.draft = ''; remember('added', JSON.stringify({ at: Date.now(), n: addedTonight() + 1 })); }
});
export function addedTonight() {
  try { const a = JSON.parse(recall('added')); return Date.now() - a.at < 12 * 3600e3 ? a.n : 0; } catch { return 0; }
}


// ------------------------------------------------------------------ playing

const gameCall = (name, more = {}) => call(name, { p_game: game().id, ...more });

export const deal = () => act('deal', async () => { await dealt(await call('deal', { p_room: s.room.id })); });
async function dealt(r) {
  await refresh('game', 'members');
  if (r.status === 'out_of_words') s.sheet = { kind: 'outOfWords', played: r.played };
  else if (r.status === 'not_enough_players') toast('You need at least 3 players to deal.');
}
export const recycleAndDeal = () => act('deal', async () => {
  await call('recycle_words', { p_room: s.room.id }); s.sheet = null;
  await dealt(await call('deal', { p_room: s.room.id }));
});
export const vetoWord = (id) => act('veto', async () => {
  const r = await call('veto_word', { p_game: id });
  if (r.status === 'no_word') { s.sheet = { kind: 'noWord', game: id }; return; }
  s.sheet = null;
  await (r.next ? dealt(r.next) : refresh('game'));
});
export const wordSaid = (id) => act('said', async () => { await call('word_said', { p_game: id }); s.sheet = null; await refresh('game'); });
export const stopGame = (id) => act('stop', async () => { await call('abandon_game', { p_game: id }); s.sheet = null; await refresh('game'); });
export const openVote = () => act('open', async () => { await gameCall('open_vote'); await refresh('game'); });

export const checkSecret = (text) => gameCall('check_secret', { p_text: text });
export const setSecret = (text) => act('secret', async () => {
  const r = await gameCall('set_secret', { p_text: capital(text) });
  if (r.status === 'empty') return toast('It needs at least one letter or number.');
  await refresh('game');
});
export const seeEverything = (on) => act('see', async () => {
  s.seeAll = on;
  await loadCard(game());
  await refresh('game', 'votes');             // looking costs the game master their vote
});

// Picks show on this phone at once. The saves go in order, and the last one counts.
let picking = 0, picks = Promise.resolve();
const theVote = () => { const g = game(); return { p_vote: g.vote_number, p_attempt: g.vote_attempt }; };
export function pick(target) {
  const g = game(), v = theVote(), now = ballot(g).find((x) => x.voter_id === s.me);
  if ((now?.locked_at && now.target_id) || s.busy.has('lock')) return;
  const to = now?.target_id === target ? null : target;
  putVote({ vote_number: v.p_vote, attempt: v.p_attempt, voter_id: s.me, target_id: to, locked_at: null }, !to);
  picking += 1; update();
  picks = picks.then(() => call('pick', { p_game: g.id, ...v, p_target: to })).catch((e) => toast(e.message))
    .then((r) => { picking -= 1; if (!picking) refresh(...(r?.status === 'ok' ? ['votes'] : ['game', 'votes'])); });
}
export const lockIn = () => act('lock', async () => {
  const g = game(), v = theVote();
  await picks;
  const r = await call('lock_in', { p_game: g.id, ...v });
  if (r.status === 'no_pick') toast('Pick someone first.');
  // Show the lock now and catch up in the background. Waiting here would swallow a quick tap in the next vote.
  const mine = r.status === 'ok' && game()?.id === g.id && ballot(g, v.p_vote, v.p_attempt).find((x) => x.voter_id === s.me);
  if (mine) putVote({ ...mine, locked_at: mine.locked_at || new Date().toISOString() });
  refresh('game', 'votes');
});
export const markAway = (member) => act('away', async () => {
  const r = await gameCall('mark_away', { ...theVote(), p_member: member });
  if (r.status === 'locked') toast('They just locked in.');
  await refresh('game', 'votes');
});
export const judge = (member, right) => act('judge', async () => { await gameCall('judge_steal', { p_member: member, p_right: right }); await refresh('game'); });
export const undoJudge = (member) => act('undo', async () => {
  const r = await gameCall('undo_steal', { p_member: member });
  if (r.status !== 'ok') toast("It's too late to undo that.");
  await refresh('game');
});
