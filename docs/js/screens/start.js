import { s, update, codeIsFree, createRoom, roomLink, toast } from '../game.js';
import { html, nothing, icons, back, button, form, typing, submit, copy, cleanCode } from '../ui.js';

let timer;
export function start() {
  // The code follows the room name until someone edits it.
  const f = form('start', { room: '', me: '', code: null, state: '' });
  const code = f.code ?? cleanCode(f.room);
  const check = () => {
    clearTimeout(timer); f.state = '';
    const now = f.code ?? cleanCode(f.room);
    if (now.length < 3) return;
    timer = setTimeout(async () => {
      const free = await codeIsFree(now).catch((e) => { toast(e.message); return null; });
      if (free !== null && now === (f.code ?? cleanCode(f.room))) { f.state = free ? 'free' : 'taken'; update(); }
    }, 400);
  };
  const short = code.length > 0 && code.length < 3, taken = f.state === 'taken', named = f.room.trim() && f.me.trim();
  const ready = named && code.length >= 3 && !taken;
  const create = () => ready && createRoom(f, code);

  return html`
  <main class="screen back">
    ${back('#', 'Home')}
    <h1>Start a room</h1>
    <p class="lead">One room per friend group. It keeps your names, your inside jokes and the words you've played.</p>
    <form id="start" @submit=${submit(create)}>
      <label for="room-name" style="margin-top:24px">Room name</label>
      <input id="room-name" class="field" .value=${f.room} @input=${typing(f, 'room', () => f.code === null && check())} placeholder="Like Friday lot" maxlength="40" autocomplete="off">
      <label for="room-code" style="margin-top:18px">Room code</label>
      <input id="room-code" class=${'field code' + (taken || short ? ' wrong' : '')} .value=${code} placeholder="Like FRIDAYLOT" autocomplete="off" autocapitalize="characters" spellcheck="false" aria-describedby="code-hint"
        @input=${(e) => { f.code = cleanCode(e.target.value); if (e.target.value !== f.code) e.target.value = f.code; check(); update(); }}>
      <p id="code-hint" role="status" class=${'fine' + (taken || short ? ' bad' : '')} style="margin-top:6px;min-height:38px">${
        short ? 'Use at least 3 letters or numbers.'
        : taken ? 'Another room already uses that code. Add a word or a number to make it yours.'
        : f.state === 'free' ? "That code is free. Capitals, spaces and emoji don't matter when friends type it."
        : "Friends type this to join. Use your group chat's name and nobody has to look it up."}</p>
      <label for="my-name" style="margin-top:12px">Your name</label>
      <input id="my-name" class="field" .value=${f.me} @input=${typing(f, 'me')} placeholder="What your friends call you" maxlength="30" autocomplete="given-name">
      <p class="fine" style="margin-top:6px">You'll be first on the room's list of names.</p>
    </form>
    <div class="panel pair" style="margin-top:20px;align-items:flex-start">${icons.list}<p class="note" style="color:var(--text)">Every shared list starts ticked, plus an Inside jokes list just for this room. Change them in room settings.</p></div>
    <div class="foot">
      ${ready ? button('red', 'Create room', create, 'create') : html`<div class="btn off">${named ? 'Pick a free room code' : 'Name the room and yourself'}</div>`}
      <p class="fine">After this, only the admin can change the code.</p>
    </div>
  </main>`;
}

export function shareRoom(f) {
  const url = roomLink();
  if (navigator.share) navigator.share({ title: 'Imposter', text: `Join ${s.room.name} on Imposter. Code: ${s.room.code.toUpperCase()}`, url }).catch(() => {});
  else copy(url, f, 'link');
}

export function ready() {
  const f = form('ready', { copied: '' });
  const me = s.members.find((m) => m.id === s.me);
  return html`
  <main class="screen">
    <span class="tag white">${icons.tick}Room created</span>
    <h1 style="font-size:60px;margin-top:16px">${s.room.name}</h1>
    <p class="lead">Now get everyone in. Send the link to your group chat, or tell them the code.</p>
    <div class="panel" style="margin-top:22px;border:1.5px solid var(--line);text-align:center">
      <div class="note">Room code</div>
      <div class="display" style="margin-top:4px;font-size:${s.room.code.length > 12 ? 40 : 60}px;letter-spacing:0.03em;text-transform:uppercase">${s.room.code}</div>
      <p class="fine" style="margin-top:8px">Friends type it on the home page.<br>Capitals, spaces and emoji don't matter.</p>
    </div>
    <h2 style="margin:18px 0 0">Room link</h2>
    <div class="withbtn"><span class="copyrow">${roomLink().replace(/^https?:\/\//, '')}</span>${button('small line', f.copied === 'link' ? 'Copied' : 'Copy link', () => copy(roomLink(), f, 'link'))}</div>
    <div style="height:10px"></div>
    ${button('small line', html`${icons.share}Share to a chat`, () => shareRoom(f))}
    <p class="fine" role="status" style="margin-top:8px;min-height:20px;text-align:center">${
      f.copied === 'link' ? 'Copied. Paste it in the group chat.' : f.copied === 'failed' ? "Couldn't copy. Press and hold the link instead." : nothing}</p>
    <div class="foot">
      <a class="btn red" href=${'#' + s.room.code}>Go to the lobby</a>
      <p class="fine">You're in as ${me?.display_name}.<br>The link and code are in room settings too.</p>
    </div>
  </main>`;
}
