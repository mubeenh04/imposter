import { s, update, claimName, addMe } from '../game.js';
import { html, nothing, bar, back, button, form, typing, submit, sheet, closeSheet } from '../ui.js';

export function names() {
  const f = form('names', { draft: '' });
  const switching = !!s.me, now = s.names.find((n) => n.member_id === s.me);
  const tap = (n) => {
    if (n.member_id === s.me) return location.replace('#' + s.room.code);
    if (n.in_use) { s.sheet = { kind: 'inUse', ...n }; return update(); }
    claimName(n.member_id);
  };
  return html`
  <main class=${'screen' + (switching ? ' back' : '')}>
    ${switching ? back('#' + s.room.code, 'Lobby') : bar(s.room.name)}
    ${switching ? nothing : html`<p class="note" style="margin:40px 0 -6px;font-size:15px">You're joining ${s.room.name}</p>`}
    <h1>Who are you?</h1>
    <p class="lead">${switching ? `This phone is ${now?.name ?? 'in the room'} right now. Tap a name to switch.` : 'Tap your name. This phone remembers you.'}</p>
    ${s.nameNote ? html`<div class="panel red" role="status" style="margin-top:16px"><span class="note">${s.nameNote}</span></div>` : nothing}
    <div class="two" style="margin-top:26px">
      ${s.names.map((n) => html`<button type="button" class="name" @click=${() => tap(n)}><span>${n.name}</span><small>${n.member_id === s.me ? 'you' : n.in_use ? 'in use' : ''}</small></button>`)}
    </div>
    <form style="margin-top:30px" @submit=${submit(() => addMe(f.draft))}>
      <label for="new-name">New here? Add yourself</label>
      <div class="withbtn">
        <input id="new-name" class="field" .value=${f.draft} @input=${typing(f, 'draft')} placeholder="Your name" maxlength="30" autocomplete="given-name">
        <button class="btn red" aria-busy=${s.busy.has('name')}>Join</button>
      </div>
    </form>
    ${switching ? nothing : html`<div class="foot quiets"><a class="quiet" href="#">Not your room? Go to the home page</a></div>`}
  </main>`;
}

export const inUseSheet = (n) => sheet(`${n.name} is in use`, html`
  <p class="lead">Another phone is ${n.name} tonight. Only take it if that's you on a different phone. The other phone will be asked who it is.</p>
  ${button('red mid', `Yes, I'm ${n.name}`, () => claimName(n.member_id), 'name')}
  ${button('plain', 'Pick another name', closeSheet)}`);
