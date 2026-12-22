import { s, tickList, setSteal, roomLink } from '../game.js';
import { html, icons, back, button, toggle, loading, form, copy, plural } from '../ui.js';

export function settings() {
  if (!s.counts) return loading('Getting the lists…');
  const f = form('settings', { copied: '' });
  const ticked = s.counts.lists.filter((l) => l.ticked), left = ticked.reduce((n, l) => n + l.left, 0);
  return html`
  <main class="screen back">
    ${back('#' + s.room.code, 'Lobby')}
    <h1 style="font-size:48px;margin-top:8px">Room settings</h1>
    <p class="note" style="margin-top:6px;font-size:15px">${s.room.name} · anyone can set the lists and steal</p>
    <h2 class="big">Word lists</h2>
    <p class="note" style="margin-bottom:10px">Deal picks the secret from the ticked lists.</p>
    <div class="checks">
      ${s.counts.lists.map((l) => html`<button type="button" class="check" role="checkbox" aria-checked=${l.ticked} @click=${() => tickList(l.list_id)}><i>${icons.box}</i><span>${l.name}</span><small>${l.own ? 'yours · ' : ''}${l.left} left</small></button>`)}
    </div>
    <p class="note" role="status" style="margin-top:10px;color:var(--text)">${ticked.length ? `${plural(ticked.length, 'list')} ticked · ${plural(left, 'word')} left to play` : 'Tick at least one list to deal.'}</p>
    <div class="panel switchrow" style="margin-top:18px">
      <div><b>Steal</b><p class="note">After the vote, each caught imposter gets one guess at the secret. A right guess wins it for the imposters.</p></div>
      ${toggle('Steal', s.room.steal_enabled, setSteal)}
    </div>
    <h2 class="big">Room code and link</h2>
    <p class="note">Only the admin can change the code.</p>
    <div class="withbtn"><span class="copyrow code">${s.room.code}</span>${button('small line', f.copied === 'code' ? 'Copied' : 'Copy code', () => copy(s.room.code.toUpperCase(), f, 'code'))}</div>
    <div class="withbtn"><span class="copyrow">${roomLink().replace(/^https?:\/\//, '')}</span>${button('small line', f.copied === 'link' ? 'Copied' : 'Copy link', () => copy(roomLink(), f, 'link'))}</div>
    <p class="fine foot" style="font-size:14px">${plural(s.counts.played, 'word')} played in this room so far. When the ticked lists run out, the app offers to put them back.</p>
  </main>`;
}
