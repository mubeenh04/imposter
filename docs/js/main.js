// Starts the app: works out which screen to show from the link and the game, and draws it.
// Links: # home, #/join, #/start, #fridaylot a room, #fridaylot/settings a page in it.
import { render } from '../lib/lit-html.js';
import { s, onUpdate, update, loadRooms, openRoom, leaveRoomScreen, refresh, roomScreen, vetoNews, toast } from './game.js';
import { html, nothing, loading, button, bar, cleanCode } from './ui.js';
import { splash, home } from './screens/home.js';
import { join } from './screens/join.js';
import { start, ready } from './screens/start.js';
import { names, inUseSheet } from './screens/names.js';
import { lobby, renameSheet, outOfWordsSheet } from './screens/lobby.js';
import { settings } from './screens/settings.js';
import { addWord } from './screens/add-word.js';
import { card, waiting, wordSaidSheet, vetoSheet, noWordSheet, vetoNewsSheet, seeAllSheet, stopSheet } from './screens/card.js';
import { vote } from './screens/vote.js';
import { result, steal, stolen } from './screens/result.js';
import { gmSecret, gmWatch } from './screens/game-master.js';

const roomScreens = { lobby, settings, add: addWord, ready, names, card, waiting, vote, result, steal, stolen, gmSecret, gmWatch };
const sheets = { inUse: inUseSheet, rename: renameSheet, outOfWords: outOfWordsSheet, wordSaid: wordSaidSheet, veto: vetoSheet, noWord: noWordSheet, seeAll: seeAllSheet, stop: stopSheet };

const lost = () => html`
  <main class="screen">
    ${bar('')}
    <h1 style="margin-top:34px">${s.lost === 'not_found' ? 'No room here' : "Can't open the room"}</h1>
    <p class="lead">${s.lost === 'not_found' ? 'No room uses that code. It may have changed, so ask someone in the group for the new link.' : s.lost}</p>
    <div class="foot stack">
      ${s.lost === 'not_found' ? html`<a class="btn red" href="#/join">Type a code</a>` : button('red', 'Try again', () => openRoom(s.route.code))}
      <a class="btn line" href="#">Home</a>
    </div>
  </main>`;

function screen() {
  if (s.route.page === 'join') return ['join', join];
  if (s.route.page === 'start') return ['start', start];
  if (s.route.page === 'home') return ['home', home];
  if (s.lost) return ['lost', lost];
  if (!s.room) return ['opening', () => loading('Opening the room…')];
  if (!s.me) return ['names', names];
  if (!s.members.some((m) => m.id === s.me)) return ['opening', () => loading('Opening the room…')];
  const name = roomScreen();
  return [name, roomScreens[name]];
}

const app = document.getElementById('app');
let shown = '';
onUpdate(() => {
  const [name, view] = screen();
  const g = s.games[0], now = name === 'vote' ? `vote ${g.id} ${g.vote_number} ${g.vote_attempt}` : name;   // each vote starts at the top
  if (now !== shown) { shown = now; s.form = { rename: s.form.rename }; if (!s.sheet?.game) s.sheet = null; scrollTo(0, 0); }
  const news = !s.splash && name === 'card' && vetoNews(), open = !s.splash && s.sheet && sheets[s.sheet.kind];
  render(html`
    ${s.offline && s.room ? html`<div class="offline" role="status">No connection. Trying again…</div>` : nothing}
    ${view()}
    ${news ? vetoNewsSheet(news) : open ? open(s.sheet) : nothing}
    <div class="toast" role="status">${s.toast}</div>
    ${s.splash ? splash(endSplash) : nothing}`, app);
  const dialog = app.querySelector('dialog');
  if (dialog && !dialog.open) { dialog.showModal(); (dialog.querySelector('input') ?? dialog.querySelector('h2')).focus(); }
  document.title = s.room && s.route.page === 'room' ? `${s.room.name} · Imposter` : 'Imposter';
});

function route() {
  let hash = location.hash.slice(1);
  try { hash = decodeURIComponent(hash); } catch { /* a mangled link */ }
  const parts = hash.split('/'), was = s.route;
  if (!parts[0] && ['join', 'start'].includes(parts[1])) s.route = { page: parts[1] };
  else {
    const code = cleanCode(parts[0] || parts[1] || '').toLowerCase();
    s.route = code ? { page: 'room', code, sub: parts[0] ? parts[1] : undefined } : { page: 'home' };
  }
  s.sheet = null;
  if (s.route.page !== 'room') {
    if (s.room || s.lost) leaveRoomScreen();
    loadRooms().catch((e) => { s.rooms ??= []; toast(e.message); });
  } else if (was.code !== s.route.code || !s.room) openRoom(s.route.code);
  else if (['settings', 'add'].includes(s.route.sub)) { s.counts = null; refresh('counts'); }
  update();
}

// The splash plays in full when you open the app, and is brief if you were just here.
const opened = Date.now();
let brief = false;
try { brief = opened - Number(localStorage.getItem('imposter-splash')) < 30 * 60e3; localStorage.setItem('imposter-splash', opened); } catch { /* private mode */ }
const splashFor = brief ? 0 : 2100;
function endSplash() { s.splash = false; update(); }
const settled = () => (s.route.page === 'room' ? s.lost || s.me || (s.room && s.names.length) : s.route.page !== 'home' || s.rooms !== null);
(function wait() {
  const age = Date.now() - opened;
  if (!s.splash) return;
  if ((age >= splashFor && settled()) || age > 8000) return endSplash();
  setTimeout(wait, 80);
})();

window.addEventListener('hashchange', route);
route();
