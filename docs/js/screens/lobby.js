import { s, update, game, isLive, mine, lobby as inTonight, takeOut, rename, setGameMaster, deal, joinLobby, leaveLobby, showNames, recycleAndDeal, nameOf, act } from '../game.js';
import { html, nothing, icons, bar, button, toggle, form, typing, submit, sheet, closeSheet, plural } from '../ui.js';

export function lobby() {
  const g = game(), live = isLive(g), me = mine(), here = inTonight();
  const gm = here.find((m) => m.is_game_master), players = here.length - (gm ? 1 : 0), imposters = players >= 12 ? 2 : 1;
  const open = (sheet) => { s.sheet = sheet; update(); };

  return html`
  <main class="screen">
    ${bar(s.room.name)}
    <h1 style="font-size:48px;margin-top:28px">Tonight's lobby</h1>
    ${live ? html`<div class="panel red" role="status" style="margin-top:16px"><b>A game is on</b><span class="note">${me.in_lobby ? "You'll be dealt into the next one." : 'Join the lobby to be dealt into the next one.'}</span></div>`
      : vetoedWithNoDeal(g, players)}
    <div class="stats">
      <div class="stat"><div class="display">${players}</div><div class="fine">${players === 1 ? 'player' : 'players'}</div></div>
      <div class="stat red"><div class="display">${imposters}</div><div class="fine">${imposters === 1 ? 'imposter' : 'imposters'}</div></div>
      <div class="stat"><div class="display">${s.room.steal_enabled ? 'On' : 'Off'}</div><div class="fine">steal</div></div>
    </div>
    <h2>In tonight</h2>
    <div class="tiles">
      ${here.map((m) => html`<div class="tile"><span>${m.display_name}${m.id === s.me || m.is_game_master
          ? html`<small class=${m.is_game_master ? 'gm' : ''}>${[m.id === s.me && 'you', m.is_game_master && 'game master'].filter(Boolean).join(' · ')}</small>` : nothing}</span>
        ${m.id === s.me
          ? html`<button type="button" class="icon" style="color:var(--text)" aria-label="Change your name" @click=${() => { s.form.rename = null; open({ kind: 'rename' }); }}>${icons.pencil}</button>`
          : html`<button type="button" class="icon" aria-label=${`Take ${m.display_name} out of the lobby`} @click=${() => takeOut(m.id)}>${icons.cross}</button>`}</div>`)}
    </div>
    <div class="panel switchrow" style="margin-top:22px">
      ${gm && gm.id !== s.me
        ? html`<div><b>${gm.display_name} is the game master</b><p class="note">They type the secret and vote. Nobody can vote for them.</p></div>`
        : html`<div><b>${gm ? "You're the game master" : 'Be the game master'}</b><p class="note">${gm ? "You type the secret and vote, and nobody can vote for you. Turn this off to play." : "Type the secret and vote, but don't get a card. Nobody can vote for you."}</p></div>${toggle('Be the game master', !!gm, setGameMaster, live)}`}
    </div>
    <div class="two" style="margin-top:14px">
      <a class="btn line small" href=${`#${s.room.code}/add`}>${icons.plus}Add a word</a>
      <a class="btn line small" href=${`#${s.room.code}/settings`}>${icons.sliders}Room settings</a>
    </div>
    <div class="quiets" style="margin-top:6px">
      <button type="button" class="quiet" @click=${showNames}>Not ${me.display_name}?</button>
      ${me.in_lobby ? html`<button type="button" class="quiet" @click=${leaveLobby}>Leave the lobby</button>` : nothing}
      ${live ? html`<button type="button" class="quiet" @click=${() => open({ kind: 'stop', game: g.id })}>Stop that game</button>` : nothing}
    </div>
    <div class="foot stay">
      ${!me.in_lobby ? button('red', "Join tonight's lobby", () => act('join', joinLobby), 'join')
      : live ? html`<div class="btn off">Waiting for this game to finish</div>`
      : players < 3 ? html`<div class="btn off">Need at least 3 players to deal</div>`
      : button('red deal', !gm ? 'Deal' : gm.id === s.me ? 'Deal: type the secret' : `Deal: ${gm.display_name} types the secret`, deal, 'deal')}
      <p class="fine">${me.in_lobby ? 'Anyone can deal. Every phone gets its card at once.' : "You're not in tonight's games yet."}</p>
    </div>
  </main>`;
}

// A veto with nothing left to deal sends everyone back here.
const vetoedWithNoDeal = (g, players) => (g?.phase === 'abandoned' && g.vetoed_by ? html`
  <div class="panel red" role="status" style="margin-top:16px"><b>${nameOf(g.vetoed_by)} vetoed the word</b>
    <span class="note">${players < 3 ? "There aren't 3 players in the lobby, so there's no new deal yet." : 'The ticked lists have no words left. Deal to put the played ones back, or tick more lists.'}</span></div>` : nothing);

export function renameSheet() {
  const now = mine()?.display_name ?? '', f = (s.form.rename ??= { draft: now });
  const name = f.draft.trim();
  const clash = s.members.find((m) => m.id !== s.me && m.display_name.trim().toLowerCase() === name.toLowerCase())?.display_name ?? (f.taken === name ? name : null);
  const ok = name && !clash && name !== now;
  return sheet('Change your name', html`
    <form @submit=${submit(() => ok && rename(f))}>
      <label for="my-new-name" style="margin-top:18px">Your name in ${s.room.name}</label>
      <input id="my-new-name" class=${'field' + (clash ? ' wrong' : '')} .value=${f.draft} @input=${typing(f, 'draft')} maxlength="30" autocomplete="off" aria-describedby="name-note">
      <p id="name-note" role="status" class=${'note' + (clash ? ' bad' : '')} style="margin-top:8px">${clash ? `${clash} is taken in this room. Pick another name.` : 'Everyone in the room sees the new name.'}</p>
      <div class="two" style="margin-top:18px">${button('line mid', 'Cancel', closeSheet)}<button class=${'btn mid ' + (ok ? 'red' : 'off')} aria-disabled=${!ok} aria-busy=${s.busy.has('rename')}>Save name</button></div>
    </form>`);
}

export const outOfWordsSheet = ({ played }) => (played ? sheet('Out of words', html`
  <p class="lead">This room has played everything on its ticked lists: ${plural(played, 'word')}. Put them back in and keep going, or tick more lists in room settings.</p>
  ${button('red mid', 'Put them back and deal', recycleAndDeal, 'deal')}
  <a class="btn plain" href=${`#${s.room.code}/settings`} @click=${closeSheet}>Room settings</a>`)
  : sheet('No words to deal', html`
  <p class="lead">The ticked lists are empty. Tick more lists in room settings, or add some words.</p>
  <a class="btn red mid" href=${`#${s.room.code}/settings`} @click=${closeSheet}>Room settings</a>
  ${button('plain', 'Not now', closeSheet)}`));
