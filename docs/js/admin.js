// The admin page: fix or remove words, and look after rooms. The database checks the
// admin on every read and change, so opening this page gives nobody else anything.
import { render } from '../lib/lit-html.js';
import { SUPABASE_URL, SUPABASE_KEY } from '../config.js';
import { html, nothing, icons, cleanCode, lastGame, plural, submit } from './helpers.js';

// Its own sign-in, kept apart from the one this phone plays with.
const db = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { storageKey: 'imposter-admin', flowType: 'pkce' } });

const s = { stage: 'loading', tab: 'words', lists: [], list: null, words: null, query: '', edit: null, draft: '', error: '', newList: '',
  rooms: null, room: null, asking: null, person: null, code: null, codeSaved: false, notice: '', toast: null, busy: false };

const app = document.getElementById('app');
const update = () => render(view(), app);
const set = (patch) => { Object.assign(s, patch); update(); };
const same = (t) => t.normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '');
const typing = (key) => (e) => set({ [key]: e.target.value, error: '' });

async function run(query) {
  const { data, error } = await query;
  if (error) throw error;
  return data;
}
async function act(fn) {
  if (s.busy) return;
  set({ busy: true });
  try { await fn(); } catch (e) { say(e.code === '23505' ? "That's already taken." : 'Something went wrong. Try again.'); }
  finally { set({ busy: false }); }
}
let timer;
function say(text, undo) {
  clearTimeout(timer);
  set({ toast: { text, undo } });
  timer = setTimeout(() => set({ toast: null }), undo ? 8000 : 4500);
}


// ------------------------------------------------------------------ signing in
async function begin() {
  const { data: { session } } = await db.auth.getSession();
  if (!session) return set({ stage: 'out' });
  const admin = await run(db.from('admins').select('user_id').limit(1));
  if (!admin.length) return set({ stage: 'stranger' });
  s.stage = 'in';
  await Promise.all([loadLists(), loadRooms()]);
  update();
}
const signIn = () => act(async () => {
  const settings = await (await fetch(SUPABASE_URL + '/auth/v1/settings', { headers: { apikey: SUPABASE_KEY } })).json();
  if (!settings.external.google) return say("Google sign-in isn't set up yet. The README has the steps.");
  await db.auth.signInWithOAuth({ provider: 'google', options: { redirectTo: location.origin + location.pathname, queryParams: { prompt: 'select_account' } } });
});
const signOut = async () => { await db.auth.signOut({ scope: 'local' }); location.replace('./'); };


// ------------------------------------------------------------------ words
async function loadLists() {
  const lists = await run(db.from('word_lists').select('id, name, room_id, room:rooms!word_lists_room_id_fkey(name), words(count), used:room_lists(count)'));
  s.lists = lists.map((l) => ({ ...l, title: l.room ? `${l.room.name}: ${l.name}` : l.name, total: l.words[0].count, used: l.used[0].count }))
    .sort((a, b) => !!a.room_id - !!b.room_id || a.title.localeCompare(b.title));
  if (!s.lists.some((l) => l.id === s.list)) s.list = s.lists[0]?.id;
  await loadWords();
}
async function loadWords() {
  const list = s.list, words = [];
  for (let from = 0; ; from += 1000) {
    const page = await run(db.from('words').select('id, list_id, text, added_by, created_at, by:room_members(display_name, room:rooms(name))').eq('list_id', list).order('text').order('id').range(from, from + 999));
    words.push(...page);
    if (page.length < 1000) break;
  }
  if (s.list === list) set({ words });
}
const pickList = (e) => { set({ list: e.target.value, words: null, query: '', edit: null }); loadWords().catch(() => say('Something went wrong. Try again.')); };
const saveWord = (w) => act(async () => {
  const text = s.draft.trim();
  if (!same(text)) return set({ error: 'Type the word, or tap Cancel.' });
  try { await run(db.from('words').update({ text }).eq('id', w.id)); }
  catch (e) { if (e.code === '23505') return set({ error: "That's already on this list." }); throw e; }
  w.text = text; s.edit = null;
});
const removeWord = (w) => act(async () => {
  await run(db.from('words').delete().eq('id', w.id));
  s.edit = null;
  await loadLists();
  say(`Removed ${w.text}`, () => act(async () => {
    const { id, list_id, text, added_by, created_at } = w;
    await run(db.from('words').insert({ id, list_id, text, added_by, created_at }));
    s.toast = null; await loadLists();
  }));
});
const addList = () => act(async () => {
  const name = s.newList.trim();
  if (!name) return;
  if (s.lists.some((l) => !l.room_id && same(l.name) === same(name))) return say('There is already a list with that name.');
  const [made] = await run(db.from('word_lists').insert({ name }).select('id'));
  s.newList = ''; s.list = made.id;
  await loadLists();
  say(`Created ${name}. Rooms can tick it in their settings.`);
});

function wordsTab() {
  const list = s.lists.find((l) => l.id === s.list);
  if (!list) return html`<p class="note" style="margin-top:18px">No lists yet.</p>`;
  const q = same(s.query), shown = (s.words ?? []).filter((w) => !q || same(w.text).includes(q));
  return html`
    <label for="list" style="margin-top:18px">List</label>
    <select id="list" class="field" .value=${s.list} @change=${pickList}>
      ${s.lists.map((l) => html`<option value=${l.id} ?selected=${l.id === s.list}>${l.title}</option>`)}
    </select>
    <p class="note" style="margin-top:8px">${plural(list.total, 'word')} · ${list.room_id ? `${list.room.name}'s own list` : `ticked by ${plural(list.used, 'room')}`}</p>
    <input type="search" class="field" style="height:48px;margin-top:14px;font-size:16px" aria-label="Search this list" .value=${s.query} @input=${typing('query')} placeholder=${`Search ${list.name}`} autocomplete="off">
    <div style="margin-top:6px">
      ${s.words === null ? html`<p class="note" style="padding:16px 0">Getting the words…</p>` : shown.map((w) => html`<div class="row">
        ${s.edit === w.id ? editing(`Edit ${w.text}`, () => saveWord(w), () => set({ edit: null, error: '' }), 60) : html`
          <div class="spread" style="align-items:center;gap:2px;min-height:56px">
            <div style="flex:1;min-width:0"><div style="font-size:17px;font-weight:600;overflow-wrap:anywhere">${w.text}</div><div class="fine">${w.by ? `Added by ${w.by.display_name}${list.room_id ? '' : ` · ${w.by.room.name}`}` : 'Starter word'}</div></div>
            <button type="button" class="icon" style="color:var(--text)" aria-label=${`Edit ${w.text}`} @click=${() => set({ edit: w.id, draft: w.text, error: '' })}>${icons.pencil}</button>
            <button type="button" class="icon bad" aria-label=${`Remove ${w.text}`} @click=${() => removeWord(w)}>${icons.bin}</button>
          </div>`}</div>`)}
    </div>
    ${s.words && !shown.length ? html`<p class="note" style="margin-top:14px">${q ? `Nothing on ${list.name} matches “${s.query.trim()}”.` : 'No words on this list yet.'}</p>` : q ? html`<p class="fine" style="margin-top:10px">${plural(shown.length, 'match', 'matches')}</p>` : nothing}
    <form style="margin-top:28px" @submit=${submit(addList)}>
      <label for="new-list">New shared list</label>
      <div class="withbtn"><input id="new-list" class="field" .value=${s.newList} @input=${typing('newList')} placeholder="Like Food" maxlength="40" autocomplete="off"><button class="btn line">Create</button></div>
      <p class="fine" style="margin-top:8px">Add words to any list from a room's lobby.</p>
    </form>`;
}

const editing = (label, save, cancel, max) => html`
  <form class="withbtn" style="margin:0;padding:6px 0;gap:6px" @submit=${submit(save)}>
    <input class="field" style="height:44px;padding:0 12px;border-color:var(--red);font-size:16px;font-weight:600" aria-label=${label} .value=${s.draft} @input=${typing('draft')} maxlength=${max} autocomplete="off">
    <button class="btn white" style="min-width:64px;font-size:15px;border-radius:12px">Save</button>
    <button type="button" class="btn" style="min-width:64px;font-size:15px;font-weight:600;padding:4px" @click=${cancel}>Cancel</button>
  </form>${s.error ? html`<p class="fine bad" role="alert" style="padding-bottom:8px">${s.error}</p>` : nothing}`;


// ------------------------------------------------------------------ rooms
async function loadRooms() {
  const rooms = await run(db.from('rooms').select('id, name, code, created_at, people:room_members(id, display_name, created_at), played:played_words(count), games(created_at)')
    .order('created_at', { referencedTable: 'games', ascending: false }).limit(1, { referencedTable: 'games' }));
  s.rooms = rooms.map((r) => ({ ...r, last: r.games[0]?.created_at ?? null, played: r.played[0].count, people: r.people.sort((a, b) => a.created_at.localeCompare(b.created_at)) }))
    .sort((a, b) => (b.last ?? b.created_at).localeCompare(a.last ?? a.created_at));
}
const about = (r) => `${plural(r.people.length, 'regular')} · ${r.played} played · ${lastGame(r.last)}`;
const deleteRoom = (r) => act(async () => {
  await run(db.from('rooms').delete().eq('id', r.id));
  s.asking = null; s.notice = `${r.name} was deleted.`;
  await Promise.all([loadRooms(), loadLists()]);
});
const saveCode = (r) => act(async () => {
  const code = s.code.toLowerCase();
  if (code.length < 3) return;
  if (code === r.code) return set({ code: null });
  try { await run(db.from('rooms').update({ code }).eq('id', r.id)); }
  catch (e) { if (e.code === '23505') return set({ error: 'That code is taken. Add a word or a number.' }); throw e; }
  s.code = null; s.codeSaved = true; await loadRooms();
});
const savePerson = (p) => act(async () => {
  const display_name = s.draft.trim().replace(/\s+/g, ' ');
  if (!display_name) return set({ error: 'Type a name, or tap Cancel.' });
  try { await run(db.from('room_members').update({ display_name }).eq('id', p.id)); }
  catch (e) { if (e.code === '23505') return set({ error: 'That name is already on the list.' }); throw e; }
  s.person = null; await loadRooms();
});
const removePerson = (p) => act(async () => {
  await run(db.from('room_members').delete().eq('id', p.id));
  s.asking = null; await loadRooms(); say(`Removed ${p.display_name}`);
});
const confirming = (title, text, yes, go) => html`
  <div class="panel red" style="margin:8px 0"><b>${title}</b><span class="note">${text}</span>
    <div class="two" style="margin-top:12px;gap:8px"><button type="button" class="btn line small" @click=${() => set({ asking: null })}>Keep</button><button type="button" class="btn red small" @click=${go}>${yes}</button></div></div>`;

const roomsTab = () => html`
  <div class="stack" style="margin-top:18px">
    ${s.notice ? html`<p class="panel note" role="status">${s.notice}</p>` : nothing}
    ${(s.rooms ?? []).map((r) => html`<div class="panel">
      <div class="spread"><div style="min-width:0"><b style="font-size:20px;overflow-wrap:anywhere">${r.name}</b><div class="note">${about(r)}</div><div class="note" style="color:var(--text);overflow-wrap:anywhere">Code: <strong>${r.code.toUpperCase()}</strong></div></div>
        ${s.asking === r.id ? nothing : html`<button type="button" class="btn line small bad" style="width:auto;flex:none;align-self:flex-start;min-height:44px;border-color:var(--red-line)" aria-label=${`Delete ${r.name}`} @click=${() => set({ asking: r.id, notice: '' })}>Delete</button>`}</div>
      ${s.asking === r.id ? confirming(`Delete ${r.name} for good?`, 'Its regulars, its own word list and its game history go too. Shared lists stay.', 'Delete for good', () => deleteRoom(r))
        : html`<button type="button" class="btn line small" style="margin-top:12px;min-height:44px" @click=${() => { set({ room: r.id, asking: null, notice: '', code: null, codeSaved: false, person: null, error: '' }); scrollTo(0, 0); }}>Change code or names</button>`}
    </div>`)}
    ${s.rooms?.length ? nothing : html`<p class="note">No rooms yet.</p>`}
    <p class="fine">Rooms stay until you delete them here. Anyone can start a new one from the home page.</p>
  </div>`;

function oneRoom(r) {
  const editingCode = s.code !== null, short = editingCode && s.code.length < 3, bad = short || (editingCode && s.error);
  return html`
    <button type="button" class="backlink" @click=${() => set({ room: null, error: '' })}>${icons.back}All rooms</button>
    <h1 style="font-size:48px;margin-top:6px">${r.name}</h1>
    <p class="note" style="margin-top:6px">${about(r)}</p>
    <h2 id="code-title" style="margin:20px 0 0">Room code</h2>
    ${editingCode ? html`<form class="withbtn" style="gap:6px" @submit=${submit(() => saveCode(r))}>
        <input class=${'field code' + (bad ? ' wrong' : ' right')} style="height:48px;padding:0 14px;font-size:24px" aria-labelledby="code-title" aria-describedby="code-note" .value=${s.code} autocomplete="off" autocapitalize="characters" spellcheck="false"
          @input=${(e) => { const c = cleanCode(e.target.value); if (e.target.value !== c) e.target.value = c; set({ code: c, error: '' }); }}>
        <button class=${'btn ' + (short ? 'off' : 'red')} style="min-width:64px;font-size:15px">Save</button><button type="button" class="btn" style="min-width:64px;font-size:15px;padding:4px" @click=${() => set({ code: null, error: '' })}>Cancel</button></form>`
      : html`<div class="withbtn"><span class="copyrow code">${r.code}</span><button type="button" class="btn line small" @click=${() => set({ code: r.code.toUpperCase(), codeSaved: false, person: null, error: '' })}>Change</button></div>`}
    <p id="code-note" role="status" class=${'note' + (bad ? ' bad' : '')} style="margin-top:8px;min-height:40px">${short ? 'Use at least 3 letters or numbers.' : editingCode ? s.error || 'The old code and link stop working. Phones already in the room stay in.'
      : s.codeSaved ? 'Saved. The old code and link no longer work, so send the group the new ones.' : 'Friends type this to join. The link uses it too.'}</p>
    <h2 style="margin:16px 0 4px">Names in this room</h2>
    ${r.people.map((p) => html`<div class="row">${s.person === p.id ? editing(`Rename ${p.display_name}`, () => savePerson(p), () => set({ person: null, error: '' }), 30)
      : s.asking === p.id ? confirming(`Remove ${p.display_name}?`, 'They drop off the list and out of the lobby. With the code, they can add themselves again.', 'Remove', () => removePerson(p))
      : html`<div class="spread" style="align-items:center;gap:2px;min-height:46px"><div style="flex:1;min-width:0;font-size:17px;font-weight:600;overflow-wrap:anywhere">${p.display_name}</div>
        <button type="button" class="icon" style="color:var(--text)" aria-label=${`Rename ${p.display_name}`} @click=${() => set({ person: p.id, draft: p.display_name, asking: null, code: null, error: '' })}>${icons.pencil}</button>
        <button type="button" class="icon bad" aria-label=${`Remove ${p.display_name}`} @click=${() => set({ asking: p.id, person: null })}>${icons.bin}</button></div>`}</div>`)}`;
}


// ------------------------------------------------------------------ the page
const gate = (title, text, ...buttons) => html`<h1 style="margin-top:34px">${title}</h1><p class="lead">${text}</p><div class="foot stack">${buttons}</div>`;

function view() {
  const room = s.rooms?.find((r) => r.id === s.room);
  const tab = (id, name) => html`<button type="button" class="chip" style="border-radius:10px;border-color:transparent;min-height:44px;font-size:16px" aria-pressed=${s.tab === id} @click=${() => set({ tab: id, asking: null, edit: null, notice: '' })}>${name}</button>`;
  return html`<main class="screen">
    <div class="bar"><a class="brand" href="./"><i></i>Imposter</a>${['in', 'stranger'].includes(s.stage) ? html`<button type="button" class="quiet" style="text-decoration:none;color:var(--text);font-weight:600" @click=${signOut}>Sign out</button>` : html`<span>Admin</span>`}</div>
    ${s.stage === 'loading' ? html`<p class="note" style="margin-top:34px" role="status">One moment…</p>`
    : s.stage === 'broken' ? gate('Admin', "Can't reach the game. Check your connection and try again.", html`<button type="button" class="btn red" @click=${() => location.reload()}>Try again</button>`)
    : s.stage === 'out' ? gate('Admin', 'Sign in to look after the word lists and rooms. Only the admin gets in. You don\'t need this to play.', html`<button type="button" class="btn white" @click=${signIn}>Sign in with Google</button>`, html`<a class="btn line" href="./">Back to the game</a>`)
    : s.stage === 'stranger' ? gate('Not the admin', "This Google account isn't the admin's. If it should be, it still has to be added in the database.", html`<button type="button" class="btn white" @click=${signOut}>Sign out</button>`)
    : room ? oneRoom(room)
    : html`<h1 style="margin-top:12px">Admin</h1><p class="note" style="margin-top:8px;font-size:15px">Signed in with Google. Only you see this.</p>
      <div class="two" style="margin-top:18px;padding:4px;gap:4px;border-radius:14px;background:var(--panel)">${tab('words', 'Word lists')}${tab('rooms', 'Rooms')}</div>
      ${s.tab === 'words' ? wordsTab() : roomsTab()}`}
  </main>
  <div class="toast" role="status" style=${s.toast ? '' : 'display:none'}>${s.toast ? html`<div class="spread" style="align-items:center"><span>${s.toast.text}</span>${s.toast.undo ? html`<button type="button" class="bad" style="padding:6px 10px;margin:-6px -6px -6px 0;font-weight:700" @click=${s.toast.undo}>Undo</button>` : nothing}</div>` : nothing}</div>`;
}

update();
begin().catch(() => set({ stage: 'broken' }));
