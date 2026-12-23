// The card, and the sheets that open from it. The imposter's screen must look exactly like
// everyone else's until the card is held, so never put a hint of the role anywhere else.
import { s, update, game, ballot, nameOf, vetoBefore, gotVetoNews, openVote, wordSaid, vetoWord, seeEverything, stopGame } from '../game.js';
import { html, nothing, icons, bar, button, sheet, closeSheet, plural } from '../ui.js';

export const gameLine = (g) => `${s.number ? `Game ${s.number} · ` : ''}${plural(g.players.length, 'player')} · ${plural(g.imposter_count, 'imposter')}`;
export const ask = (kind) => { s.held = false; s.sheet = { kind, game: game().id }; update(); };

const hold = (e) => { if (e.button) return; s.held = true; update(); };
const letGo = () => { if (s.held) { s.held = false; update(); } };
const keyHold = (e) => { if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); if (!e.repeat) hold(e); } };
window.addEventListener('blur', letGo);

const hiddenFace = html`<span><span class="bars" aria-hidden="true"><i></i><i style="width:72%"></i></span>${icons.finger}<b>Press and hold to see your card</b>Let go and it hides again</span>`;
const face = (c) => (!c ? 'Getting your card…'
  : c.role === 'imposter' ? html`<span class="display">You're the imposter</span>`
  : html`<span class=${'display' + (c.word?.length > 24 ? ' long' : '')}>${c.word}</span>`);

export const whoStarts = (g) => html`
  <div class="panel pair" style="margin-top:12px">${icons.round}<span><b style="font-size:20px">${nameOf(g.starter_id)} starts</b><span class="note">Clockwise, two laps, one word each.</span></span></div>`;

export function card() {
  const g = game(), veto = vetoBefore();
  return html`
  <main class="screen">
    ${bar(gameLine(g))}
    <h1 style="font-size:34px;margin:22px 0 0">${veto ? 'Your new card' : 'Your card'}</h1>
    ${veto ? html`<p class="bad" role="status" style="margin-top:6px;font-size:15px">${veto.mine ? 'You' : nameOf(veto.by)} vetoed the last word.</p>` : nothing}
    <div style="flex:none;height:14px"></div>
    <button type="button" class="card" aria-label="Your card. Press and hold to see it." @pointerdown=${hold} @pointerup=${letGo} @pointerleave=${letGo} @pointercancel=${letGo}
      @keydown=${keyHold} @keyup=${letGo} @contextmenu=${(e) => e.preventDefault()}>${s.held ? html`<span aria-live="assertive">${face(s.card)}</span>` : hiddenFace}</button>
    <button type="button" class="btn line small" style="margin-top:10px;font-size:16px;color:var(--text)" @click=${() => ask('veto')}>Don't know it? Veto the word</button>
    ${whoStarts(g)}
    <div class="foot">
      <div class="two">${button('redline mid', 'Word said', () => ask('wordSaid'))}${button('white mid', 'Open the vote', openVote, 'open')}</div>
      <div class="quiets" style="margin-bottom:-12px"><button type="button" class="quiet" @click=${() => ask('stop')}>Stop this game</button></div>
    </div>
  </main>`;
}

export const waiting = () => {
  const g = game(), veto = vetoBefore(), gm = nameOf(g.game_master_id);
  return html`
  <main class="screen">
    ${bar(gameLine(g))}
    <h1 style="font-size:46px;margin-top:22px">${gm} is typing ${veto ? 'a new secret' : 'the secret'}</h1>
    <p class="lead" role="status">${veto ? `${veto.mine ? 'You' : nameOf(veto.by)} vetoed the last word. ` : ''}Your card lands here as soon as it's in.</p>
    <div class="card" aria-hidden="true" style="margin-top:22px"><span><span class="bars"><i></i><i style="width:72%"></i></span><span class="loading"><i></i></span></span></div>
    <div class="foot quiets"><button type="button" class="quiet" @click=${() => ask('stop')}>Stop this game</button></div>
  </main>`;
};

// ------------------------------------------------------------------ sheets
export const wordSaidSheet = ({ game }) => sheet('Was the secret said?', html`
  <p class="lead">Only if someone said it as their clue, exactly. The game ends and the imposter wins.</p>
  ${button('red mid', 'Yes, it was said', () => wordSaid(game), 'said')}
  ${button('plain', 'No, keep playing', closeSheet)}`);

export const vetoSheet = ({ game }) => sheet("Don't know the word?", html`
  <p class="lead">Veto it and everyone gets a new word and a new deal, so the imposter may change. They'll all see it was you.</p>
  ${button('red mid', 'Veto the word', () => vetoWord(game), 'veto')}
  ${button('plain', 'No, keep playing', closeSheet)}`);

export const noWordSheet = () => sheet('Nothing to veto', html`
  <p class="lead">Only someone who has the word can veto it.</p>
  ${button('white mid', 'Back to my card', closeSheet)}`);

export const vetoNewsSheet = (v) => sheet(`${nameOf(v.by)} vetoed the word`, html`
  <p class="lead">Forget the last one. There's a new word, and the imposter may have changed, so check your card again.</p>
  ${button('red mid', 'See my new card', () => gotVetoNews(v))}`, () => gotVetoNews(v));

export const seeAllSheet = () => {
  const g = game(), locked = ballot(g).some((v) => v.voter_id === s.me && v.locked_at && v.target_id);
  return sheet(g.imposter_count === 2 ? 'See the imposters?' : 'See the imposter?', html`
  <p class="lead">You'll know the answer, so you ${locked ? "won't vote again in this game. The vote you locked in still counts." : "won't get a vote in this game."}</p>
  ${button('red mid', 'Show me', () => { closeSheet(); seeEverything(true); })}
  ${button('plain', 'No, let me guess', closeSheet)}`);
};

export const stopSheet = ({ game }) => sheet('Stop this game?', html`
  <p class="lead">It ends for everyone with no result, and the word stays scratched off.</p>
  ${button('red mid', 'Stop the game', () => stopGame(game), 'stop')}
  ${button('plain', 'No, keep playing', closeSheet)}`);
