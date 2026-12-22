import { s } from '../game.js';
import { html, icons, bar, lastGame } from '../ui.js';

export const splash = (skip) => html`
  <button type="button" class="splash" aria-label="Imposter is loading. Tap to skip." @click=${skip}>
    <span class="word"><i></i>Imposter</span>
    <p>Everyone gets the secret.<br>Except the imposter.</p>
    <span class="loading"><i></i></span>
  </button>`;

export const home = () => (s.rooms?.length ? returning() : firstTime());

const firstTime = () => html`
  <main class="screen">
    <div class="hero"><i></i><h1>Imposter</h1></div>
    <p class="lead" style="font-size:19px;line-height:1.35">Everyone gets the secret.<br>Except the imposter.</p>
    <div class="fan" aria-hidden="true">
      <div><i style="width:70%"></i><i style="width:90%"></i><i style="width:55%"></i></div>
      <div><i style="width:80%"></i><i style="width:60%"></i><i style="width:85%"></i></div>
      <div>The secret<i style="width:88%"></i><i style="width:64%"></i><span style="margin-top:auto">Hold to see your card</span></div>
    </div>
    <div class="stack">
      <a class="btn red" href="#/join">Join a room</a>
      <a class="btn line" href="#/start">Start a room</a>
    </div>
    <p class="note" style="margin-top:14px;text-align:center">Got a room link? Just open it. No app, no sign-up.</p>
    <div class="quiets"><a class="quiet" href="admin.html">Admin sign-in</a></div>
  </main>`;

const returning = () => html`
  <main class="screen">
    ${bar('')}
    <h1 style="margin-top:34px">Your rooms</h1>
    <p class="lead">This phone remembers you in these rooms. Tap one to go straight in.</p>
    <div class="stack" style="margin-top:22px">
      ${s.rooms.map((r) => html`<a class="roomlink" href=${'#' + r.code}><span><b>${r.name}</b><span class="note">You're ${r.my_name} · ${lastGame(r.last_game_at)}</span></span>${icons.next}</a>`)}
    </div>
    <h2 style="margin-top:28px">Another room?</h2>
    <div class="two">
      <a class="btn line mid" href="#/join">Join a room</a>
      <a class="btn line mid" href="#/start">Start a room</a>
    </div>
    <div class="foot quiets"><a class="quiet" href="admin.html">Admin sign-in</a></div>
  </main>`;
