import { s, update, addWord as save, addedTonight } from '../game.js';
import { html, nothing, back, loading, form, typing, submit } from '../ui.js';

const notes = {
  added: (list) => ['✓', `Added to ${list}`, "It's hidden now. Add another while you're here."],
  duplicate: (list) => ['!', `Already in ${list}`, 'Someone beat you to it. Try another one.'],
  empty: () => ['?', 'Type a word first', 'It needs at least one letter or number.'],
};

export function addWord() {
  if (!s.counts) return loading('Getting the lists…');
  const f = form('add', { list: s.counts.lists[0].list_id, draft: '', note: null });
  const [mark, title, text] = f.note ? notes[f.note.status](f.note.list) : [];
  return html`
  <main class="screen back">
    ${back('#' + s.room.code, 'Lobby')}
    <h1 style="font-size:48px;margin-top:12px">Add a word</h1>
    <p class="lead">It goes in blind. Once it's in, only the admin can see it, so it can still surprise you.</p>
    <h2>Add it to</h2>
    <div class="chips">
      ${s.counts.lists.map((l) => html`<button type="button" class="chip" aria-pressed=${f.list === l.list_id} @click=${() => { f.list = l.list_id; f.note = null; update(); }}>${l.name}</button>`)}
    </div>
    <form style="margin-top:24px" @submit=${submit(() => save(f))}>
      <label for="word">Word or name</label>
      <div class="withbtn">
        <input id="word" class="field" .value=${f.draft} @input=${typing(f, 'draft')} placeholder="A film, a song, a joke" maxlength="60" autocomplete="off">
        <button class="btn red" aria-busy=${s.busy.has('word')}>Add</button>
      </div>
    </form>
    <div role="status" style="margin-top:16px">
      ${f.note ? html`<div class=${'panel pair' + (f.note.status === 'duplicate' ? ' red' : '')} style="align-items:flex-start"><span class="dot" style=${f.note.status === 'duplicate' ? 'background:var(--red)' : ''}>${mark}</span><span><b>${title}</b><span class="note">${text}</span></span></div>` : nothing}
    </div>
    <div class="foot note">
      <p style="padding-top:18px;border-top:1px solid var(--faint-line)"><strong style="color:var(--ink);font-weight:600">${addedTonight()}</strong> added from this phone tonight. You won't see which.</p>
      <p style="margin-top:6px">Full names are fine, like Taylor Swift. Capitals, spaces and accents don't count when checking for duplicates.</p>
    </div>
  </main>`;
}
