// The admin page: add, fix, move, copy or remove words, and look after rooms. The database checks the
// admin on every read and change, so opening this page gives nobody else anything.
import { render } from '../lib/lit-html.js';
import { SUPABASE_URL, SUPABASE_KEY } from '../config.js';
import { html, nothing, icons, capital, cleanCode, joinNames, lastGame, plural, submit } from './helpers.js';

// Its own sign-in, kept apart from the one this phone plays with.
const db = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { storageKey: 'imposter-admin', flowType: 'pkce' } });

const s = { stage: 'loading', tab: 'words', lists: [], list: null, words: null, query: '', edit: null, draft: '', error: '', newList: '',
  adding: false, lines: '', added: '', addError: '', ticked: new Set(), sheet: null, there: [],
  rooms: null, room: null, asking: null, person: null, code: null, codeSaved: false, notice: '', toast: null, busy: false };

const app = document.getElementById('app');
const update = () => {
  render(view(), app);
  const dialog = app.querySelector('dialog');
  if (dialog && !dialog.open) { dialog.showModal(); dialog.querySelector('h2').focus(); }
};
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
    const page = await run(db.from('words').select('id, list_id, text, normalized, added_by, created_at, by:room_members(display_name, room_id, room:rooms(name))').eq('list_id', list).order('text').order('id').range(from, from + 999));
    words.push(...page);
    if (page.length < 1000) break;
  }
  if (s.list === list) set({ words });
}
const showList = (id) => {
  set({ tab: 'words', list: id, words: null, query: '', edit: null, added: '', ticked: new Set() });
  loadWords().catch(() => say('Something went wrong. Try again.'));
};
const saveWord = (w) => act(async () => {
  const text = s.draft.trim();
  if (!same(text)) return set({ error: 'Type the word, or tap Cancel.' });
  let row;
  try { [row] = await run(db.from('words').update({ text }).eq('id', w.id).select('text, normalized')); }
  catch (e) { if (e.code === '23505') return set({ error: "That's already on this list." }); throw e; }
  Object.assign(w, row); s.edit = null;
});
const removeWord = (w) => act(async () => {
  await run(db.from('words').delete().eq('id', w.id));
  s.edit = null; s.ticked.delete(w.id);
  await loadLists();
  say(`Removed ${w.text}`, undoing(() => putBack([w])));
});

// ---- adding, moving and copying
const own = (name) => name + (/s$/i.test(name) ? "'" : "'s");
const called = (l) => l.room ? `${own(l.room.name)} inside jokes` : l.name;
const wereThere = (texts) => !texts.length ? '' : ` ${texts.length > 2 ? `${texts.length} of them` : joinNames(texts)} ${texts.length > 1 ? 'were' : 'was'} already there.`;
const undoing = (fn) => () => act(async () => { set({ toast: null }); try { await fn(); } finally { await loadLists(); } });

// Long selections go to the database a hundred at a time.
async function batches(items, fn) {
  const rows = [];
  for (let i = 0; i < items.length; i += 100) rows.push(...await run(fn(items.slice(i, i + 100))));
  return rows;
}
const ids = (words) => words.map((w) => w.id);
const remove = (which) => batches(which, (b) => db.from('words').delete().in('id', b).select('id'));
const move = (words, list_id) => batches(ids(words), (b) => db.from('words').update({ list_id }).in('id', b).select('id'));
const putBack = (words) => batches(words.map(({ id, list_id, text, added_by, created_at }) => ({ id, list_id, text, added_by, created_at })), (b) => db.from('words').insert(b).select('id'));
// Puts in the ones that aren't on that list yet, and says which went in.
const insertNew = (rows) => batches(rows, (b) => db.from('words').upsert(b, { onConflict: 'list_id,normalized', ignoreDuplicates: true }).select('id, text'));
const whereElse = (words) => batches(words.map((w) => w.normalized), (b) => db.from('words').select('list_id, normalized').in('normalized', b));

const typedWords = () => {
  const seen = new Set();
  return s.lines.split('\n').map((x) => capital(x.replace(/\s+/g, ' '))).filter((x) => same(x) && !seen.has(same(x)) && seen.add(same(x)));
};
async function addTo(list, texts) {
  const rows = await insertNew(texts.map((text) => ({ list_id: list.id, text }))), went = new Set(rows.map((r) => r.text));
  await loadLists();
  return { rows, there: texts.filter((t) => !went.has(t)) };
}
const addWords = (list) => act(async () => {
  const texts = typedWords(), long = texts.find((t) => [...t].length > 60);
  if (!texts.length) return;
  if (long) return set({ added: '', addError: `“${[...long].slice(0, 24).join('')}…” is too long. Keep each one to 60 letters.` });
  const { rows, there } = await addTo(list, texts);
  set({ lines: '', addError: '', query: '', added: ((rows.length ? `Added ${plural(rows.length, 'word')}.` : '') + wereThere(there)).trim() });
});
const addSearched = (list) => act(async () => {
  const text = capital(s.query.replace(/\s+/g, ' ')), { rows, there } = await addTo(list, [text]);
  s.query = '';
  say(rows.length ? `Added ${text}` : wereThere(there).trim(), rows.length ? undoing(() => remove(ids(rows))) : undefined);
});

const picked = () => (s.words ?? []).filter((w) => s.ticked.has(w.id));
const tick = (w) => {
  if (s.busy) return;   // the rows are about to shift, so this tap could land on the wrong word
  if (!s.ticked.delete(w.id)) s.ticked.add(w.id);
  set({ adding: false, added: '', edit: null, toast: null });
};
const openSheet = (kind) => act(async () => { s.there = await whereElse(picked()); s.sheet = kind; });
const closeSheet = () => set({ sheet: null });
const sendTo = (list) => act(async () => {
  const moving = s.sheet === 'move', words = picked(), taken = new Set((await whereElse(words)).filter((x) => x.list_id === list.id).map((x) => x.normalized));
  const going = words.filter((w) => !taken.has(w.normalized)), there = words.filter((w) => taken.has(w.normalized)), from = s.list;
  let made = [];
  try {
    if (moving) { await move(going, list.id); await remove(ids(there)); }
    else made = await insertNew(going.map(({ text, added_by, created_at }) => ({ list_id: list.id, text, added_by, created_at })));
  } finally { s.sheet = null; s.ticked = new Set(); await loadLists(); }
  const n = moving ? words.length : made.length;
  say((n ? `${moving ? 'Moved' : 'Copied'} ${plural(n, 'word')} to ${called(list)}.` : 'Nothing to copy.') + wereThere(there.map((w) => w.text)),
    n ? undoing(async () => { if (moving) { await move(going, from); await putBack(there); } else await remove(ids(made)); }) : undefined);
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
  const shared = s.lists.filter((l) => !l.room_id), jokes = s.lists.filter((l) => l.room_id);
  return html`
    <label for="list" style="margin-top:18px">List</label>
    <select id="list" class="field" .value=${s.list} @change=${(e) => showList(e.target.value)}>
      ${[['Shared lists', shared], ['Inside jokes', jokes]].map(([title, lists]) => lists.length ? html`<optgroup label=${title}>${lists.map((l) => html`<option value=${l.id} ?selected=${l.id === s.list}>${l.title}</option>`)}</optgroup>` : nothing)}
    </select>
    <p class="note" style="margin-top:8px">${plural(list.total, 'word')} · ${list.room_id ? `${own(list.room.name)} own list` : `ticked by ${plural(list.used, 'room')}`}</p>
    <div class="withbtn" style="gap:8px;margin-top:14px">
      <div class="search">${icons.search}<input type="search" class="field" aria-label="Search this list" .value=${s.query} @input=${typing('query')} placeholder=${`Search ${list.name}`} autocomplete="off"></div>
      <button type="button" class="btn white" aria-label=${`Add words to ${called(list)}`} aria-expanded=${s.adding} @click=${() => { set({ adding: !s.adding, added: '', addError: '', edit: null, ticked: new Set() }); if (s.adding) document.getElementById('new-words').focus(); }}>${icons.add}Add</button>
    </div>
    ${s.adding ? addPanel(list) : nothing}
    <div style="margin-top:6px">
      ${s.words === null ? html`<p class="note" style="padding:16px 0">Getting the words…</p>` : shown.map((w) => html`<div class="row">
        ${s.edit === w.id ? editing(`Edit ${w.text}`, () => saveWord(w), () => set({ edit: null, error: '' }), 60) : html`
          <div class="spread" style="align-items:center;gap:2px;min-height:56px">
            <button type="button" class="check tick" role="checkbox" aria-checked=${s.ticked.has(w.id)} aria-label=${`Tick ${w.text}`} @click=${() => tick(w)}><i>${icons.box}</i></button>
            <div style="flex:1;min-width:0"><div style="font-size:17px;font-weight:600;overflow-wrap:anywhere">${w.text}</div><div class="fine">${addedBy(w, list)}</div></div>
            <button type="button" class="icon" style="color:var(--text)" aria-label=${`Edit ${w.text}`} @click=${() => set({ edit: w.id, draft: w.text, error: '' })}>${icons.pencil}</button>
            <button type="button" class="icon bad" aria-label=${`Remove ${w.text}`} @click=${() => removeWord(w)}>${icons.bin}</button>
          </div>`}</div>`)}
    </div>
    ${s.words && !shown.length ? html`<p class="note" style="margin-top:14px">${q ? `Nothing on ${list.name} matches “${s.query.trim()}”.` : 'No words on this list yet.'}</p>
      ${q && [...s.query.trim()].length <= 60 ? html`<button type="button" class="btn line small" style="margin-top:12px;width:auto;align-self:flex-start" @click=${() => addSearched(list)}>${`Add “${capital(s.query)}” to this list`}</button>` : nothing}` : q ? html`<p class="fine" style="margin-top:10px">${plural(shown.length, 'match', 'matches')}</p>` : nothing}
    <form style="margin-top:28px" @submit=${submit(addList)}>
      <label for="new-list">New shared list</label>
      <div class="withbtn"><input id="new-list" class="field" .value=${s.newList} @input=${typing('newList')} placeholder="Like Food" maxlength="40" autocomplete="off"><button class="btn line">Create</button></div>
      <p class="fine" style="margin-top:8px">Rooms can tick it in their settings.</p>
    </form>
    ${s.ticked.size ? tickBar() : nothing}
    ${s.sheet && picked().length ? whereSheet([['Shared lists', shared], ['Inside jokes', jokes]]) : nothing}`;
}

// The starter words all went in at one moment. A later word with nobody's name on it is the admin's.
const STARTERS = new Date('2026-12-22T20:34:00Z');
const addedBy = (w, list) => w.by ? `Added by ${w.by.display_name}${w.by.room_id === list.room_id ? '' : ` · ${w.by.room.name}`}` : new Date(w.created_at) < STARTERS ? 'Starter word' : 'Added by you';

function addPanel(list) {
  const n = typedWords().length;
  return html`<form class="panel" style="margin-top:12px;padding:16px" @submit=${submit(() => addWords(list))}>
    <label for="new-words" style="font-size:16px;font-weight:700">Add to ${called(list)}</label>
    <p id="new-words-help" class="note" style="margin-top:4px">One word or name per line. You can paste a whole list.</p>
    <textarea id="new-words" class="field" aria-describedby="new-words-help" .value=${s.lines} @input=${(e) => set({ lines: e.target.value, added: '', addError: '' })} autocomplete="off"></textarea>
    <p class=${'note' + (s.addError ? ' bad' : '')} role="status" style=${s.addError ? 'margin-top:10px' : s.added ? 'margin-top:10px;color:var(--ink)' : ''}>${s.addError || s.added}</p>
    <div class="two" style="gap:8px;margin-top:12px"><button type="button" class="btn line small" @click=${() => set({ adding: false, added: '', addError: '' })}>Done</button>
      <button class=${'btn small ' + (n ? 'red' : 'off')} aria-disabled=${!n} aria-busy=${s.busy}>${n > 1 ? `Add ${n} words` : 'Add'}</button></div>
  </form>`;
}
const tickBar = () => html`<div class="tickbar" role="region" aria-label="Ticked words">
    <div class="spread" style="align-items:center"><b role="status">${plural(picked().length, 'word')} ticked</b><button type="button" class="quiet" style="margin-right:-8px;text-decoration:none;color:var(--text);font-size:15px;font-weight:600" @click=${() => set({ ticked: new Set() })}>Clear</button></div>
    <div class="two" style="gap:8px;margin-top:4px"><button type="button" class="btn small" style="border-color:var(--ink)" aria-busy=${s.busy} @click=${() => openSheet('copy')}>Copy to…</button><button type="button" class="btn white small" aria-busy=${s.busy} @click=${() => openSheet('move')}>Move to…</button></div>
  </div>`;

function whereSheet(groups) {
  const words = picked(), names = words.map((w) => w.text);
  const already = (l) => s.there.filter((x) => x.list_id === l.id).length;
  return html`<dialog aria-labelledby="where" @cancel=${(e) => { e.preventDefault(); closeSheet(); }}>
    <h2 id="where" tabindex="-1">${s.sheet === 'move' ? 'Move' : 'Copy'} ${plural(words.length, 'word')} to</h2>
    <p class="note" style="margin-top:8px;overflow-wrap:anywhere">${names.length > 3 ? `${names.slice(0, 2).join(', ')} and ${names.length - 2} more` : joinNames(names)}</p>
    ${groups.map(([title, lists]) => [title, lists.filter((l) => l.id !== s.list)]).map(([title, lists]) => lists.length ? html`<h3>${title}</h3>
      ${lists.map((l) => html`<button type="button" class="place" aria-busy=${s.busy} @click=${() => sendTo(l)}><span>${l.room ? l.room.name : l.name}</span><small class=${already(l) ? 'there' : ''}>${already(l) ? `${already(l)} already there` : plural(l.total, 'word')}</small></button>`)}` : nothing)}
    <button type="button" class="btn plain" @click=${closeSheet}>Cancel</button>
  </dialog>`;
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
        : html`<div class="two" style="gap:8px;margin-top:12px">
          <button type="button" class="btn line small" style="min-height:44px" aria-label=${`Inside jokes for ${r.name}`} @click=${() => { set({ asking: null, notice: '', adding: false }); showList(s.lists.find((l) => l.room_id === r.id).id); scrollTo(0, 0); }}>Inside jokes</button>
          <button type="button" class="btn line small" style="min-height:44px" aria-label=${`Code and names for ${r.name}`} @click=${() => { set({ room: r.id, asking: null, notice: '', code: null, codeSaved: false, person: null, error: '' }); scrollTo(0, 0); }}>Code and names</button></div>`}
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
  const tab = (id, name) => html`<button type="button" class="chip" style="border-radius:10px;border-color:transparent;min-height:44px;font-size:16px" aria-pressed=${s.tab === id} @click=${() => set({ tab: id, asking: null, edit: null, notice: '', adding: false, added: '', ticked: new Set() })}>${name}</button>`;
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
