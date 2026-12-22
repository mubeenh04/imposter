import { s, act, findRoom, toast } from '../game.js';
import { html, nothing, icons, back, button, form, typing, submit, plural, lastGame, cleanCode } from '../ui.js';

// A pasted link ends in /#code. Anything else is the code itself.
const codeIn = (text) => cleanCode(/:\/\/|\/#/.test(text) ? text.replace(/^[^#]*#\/?/, '').replace(/\/.*$/, '') : text);

export function join() {
  const f = form('join', { draft: '', found: null, missing: false });
  const code = codeIn(f.draft), ready = code.length >= 3, been = s.rooms?.length > 0;
  const find = () => ready && act('find', async () => {
    const r = await findRoom(code);
    f.found = r.status === 'ok' ? r : null; f.missing = !f.found;
  });
  const paste = async () => {
    try { f.draft = await navigator.clipboard.readText(); f.found = null; f.missing = false; if (codeIn(f.draft).length >= 3) act('find', async () => { const r = await findRoom(codeIn(f.draft)); f.found = r.status === 'ok' ? r : null; f.missing = !f.found; }); }
    catch { document.getElementById('code').focus(); toast('Press and hold in the box to paste.'); }
  };
  const mine = f.found?.names.find((n) => n.member_id === f.found.me);

  return html`
  <main class="screen back">
    ${back('#', 'Home')}
    <h1>Join a room</h1>
    <p class="lead">${been ? "Type a new room's code, or tap a room you've joined before." : "Type your group's room code. It's often the name of your group chat."}</p>
    <form @submit=${submit(find)} style="margin-top:26px">
      <label for="code">Room code</label>
      <div class="withbtn">
        <input id="code" class=${'field code' + (f.found ? ' right' : f.missing ? ' wrong' : '')} style="height:64px;font-size:30px" .value=${f.draft} @input=${typing(f, 'draft', () => { f.found = null; f.missing = false; })}
          enterkeyhint="search" autocomplete="off" autocapitalize="characters" spellcheck="false">
        ${button('line', 'Paste', paste)}
      </div>
    </form>
    <div role="status" style="margin-top:12px">
      ${f.found ? html`<div class="panel pair" style="border:1.5px solid var(--line)"><span class="dot" style="width:40px;height:40px">${icons.tick}</span>
          <span><b style="font-size:20px">${f.found.name}</b><span class="note">${mine ? `You've joined this one before, as ${mine.name}.` : plural(f.found.names.length, 'regular')}</span></span></div>`
      : f.missing ? html`<div class="panel red"><b>No room with that code</b><span class="note">Check the spelling with someone in the group.</span></div>`
      : html`<p class="note" style="color:var(--dim)">Capitals, spaces and emoji don't matter. A pasted room link works too.</p>`}
    </div>
    ${f.found ? nothing : html`<h2 style="margin:30px 0 8px">Rooms you've joined</h2>
      ${been ? html`<div class="stack">${s.rooms.map((r) => html`<a class="roomlink" href=${'#' + r.code}><span><b>${r.name}</b><span class="note">You're ${r.my_name} · ${lastGame(r.last_game_at)}</span></span><span>Rejoin</span></a>`)}</div>`
      : html`<p class="note" style="padding:16px;border-radius:16px;border:1.5px dashed var(--line)">None on this phone yet. Once you've joined a room, tap it here to rejoin.</p>`}`}
    <div class="foot">
      ${f.found ? html`<a class="btn red" href=${'#' + f.found.code}>${mine ? 'Rejoin' : 'Join'} ${f.found.name}</a>`
      : ready ? button('red', 'Find room', find, 'find')
      : html`<div class="btn off">${been ? 'Tap a room or type a code' : 'Type the code to join'}</div>`}
      <p class="fine">${been ? 'On a new phone, use the code and tap your name.' : 'Opening the room link skips this step.'}</p>
    </div>
  </main>`;
}
