import { s, update, game, playersOf, votersOf, ballot, nameOf, vetoBefore, checkSecret, setSecret, stopGame, openVote, seeEverything } from '../game.js';
import { html, nothing, icons, button, toggle, typing, submit, joinNames } from '../ui.js';
import { gameLine, whoStarts, ask } from './card.js';
import { voteCount } from './vote.js';

const notes = {
  new: () => ['New word', `It'll go on ${s.room.name}'s own list, marked as played.`],
  on_list: (list) => [`On the ${list} list`, "It'll be scratched off, so Deal won't pick it again here."],
  played: () => ['Played here before', 'It came up in this room already. You can still use it.'],
};

let timer;
export function gmSecret() {
  const g = game(), veto = vetoBefore();
  if (s.form.secret?.game !== g.id) s.form.secret = { game: g.id, draft: '', note: null };
  const f = s.form.secret, ready = /[\p{L}\p{N}]/u.test(f.draft);
  const check = () => {
    clearTimeout(timer); f.note = null;
    const text = f.draft;
    timer = setTimeout(async () => {
      const r = await checkSecret(text).catch(() => null);
      if (r && f.draft === text && notes[r.status]) { f.note = r; update(); }
    }, 350);
  };
  const go = () => { if (ready) { clearTimeout(timer); setSecret(f.draft); } };
  const [title, text] = f.note ? notes[f.note.status](f.note.list) : [];
  const n = g.players.length;
  return html`
  <main class="screen back">
    <button type="button" class="backlink" @click=${() => stopGame(g.id)}>${icons.back}Lobby</button>
    ${veto ? html`<div class="panel red" role="status" style="margin-top:12px"><b>${nameOf(veto.by)} vetoed ${s.lastWord ?? 'your word'}</b><span class="note">Everyone's waiting for a new word from you.</span></div>`
      : html`<span class="tag" style="margin-top:14px">You're the game master</span>`}
    <h1>${veto ? 'Type another' : 'Type the secret'}</h1>
    <p class="lead">Hide your screen. ${veto ? 'The app picks the imposter and who starts all over again.' : 'The app still picks the imposter and who starts.'}</p>
    <form id="secret-form" style="margin-top:26px" @submit=${submit(go)}>
      <label for="secret">Secret word or name</label>
      <input id="secret" class="field" style="height:58px;font-size:18px" .value=${f.draft} @input=${typing(f, 'draft', check)} placeholder="Anything the group will know" maxlength="60" autocomplete="off">
    </form>
    <div role="status">${f.note ? html`<div class=${'panel pair' + (f.note.status === 'played' ? ' red' : '')} style="margin-top:12px;align-items:flex-start">${icons.list}<span><b>${title}</b><span class="note">${text}</span></span></div>` : nothing}</div>
    <div class="stats">
      <div class="stat"><div class="display">${n}</div><div class="fine">players besides you</div></div>
      <div class="stat red"><div class="display">${g.imposter_count}</div><div class="fine">${g.imposter_count === 1 ? 'imposter' : 'imposters'}</div></div>
    </div>
    <div class="foot">
      ${ready ? button('red deal', 'Deal', go, 'secret') : html`<div class="btn off">Type the secret to deal</div>`}
      <p class="fine">You won't get a card, but you'll vote with everyone else.</p>
    </div>
  </main>`;
}

export function gmWatch() {
  const g = game(), c = s.card, players = playersOf(g), votes = ballot(g), voters = votersOf(g, votes), voting = g.phase === 'voting';
  const bad = c?.imposters ?? [], locked = votes.filter((v) => v.locked_at);
  const names = joinNames(players.filter((p) => bad.includes(p.id)).map((p) => p.name));
  const tally = players.map((p) => ({ p, n: voteCount(votes, p.id), from: voters.filter((x) => votes.some((v) => v.voter_id === x.id && v.target_id === p.id)) })).filter((x) => x.n).sort((a, b) => b.n - a.n);
  const out = players.find((p) => p.voted_out_in !== null);
  return html`
  <main class="screen">
    <div class="bar"><span class="tag">Game master</span><span>${gameLine(g)}</span></div>
    <div class="panel" style="margin-top:18px;padding:20px;border:1.5px solid var(--line);border-radius:20px;text-align:center">
      <div class="note" style="font-size:15px">The secret</div>
      <div class="display" style="margin-top:6px;font-size:${c?.word?.length > 24 ? 40 : 56}px;line-height:0.95">${c?.word ?? '…'}</div>
      ${c?.list ? html`<div class="fine" style="margin-top:8px;font-size:14px">Scratched off the ${c.list} list</div>` : nothing}
    </div>
    <div class="panel switchrow" style="margin-top:12px">
      <div><b>See everything</b><p class="note">${s.seeAll ? `You can see who the ${g.imposter_count === 2 ? 'imposters are' : 'imposter is'}.` : g.game_master_saw ? 'Off: you only see the word.' : 'Off: you only see the word. Turn it on and you lose your vote.'}</p></div>
      ${toggle('See everything', s.seeAll, (on) => (on && !g.game_master_saw ? ask('seeAll') : seeEverything(on)))}
    </div>
    ${s.seeAll && names ? html`<div class="panel red spread" style="margin-top:10px;align-items:center"><span class="note" style="font-size:15px">${g.imposter_count === 2 ? 'The imposters' : 'The imposter'}</span><span class="display" style="font-size:30px;color:var(--red);text-align:right">${names}</span></div>` : nothing}
    ${voting ? html`
      <div class="spread" style="margin-top:14px;align-items:baseline"><h2 class="display" style="margin:0;font-size:30px;font-weight:700">Votes coming in</h2><span class="note" role="status">${locked.length} of ${voters.length} locked in</span></div>
      <div class="meter" style="margin-top:10px"><i style="width:${Math.round((locked.length / voters.length) * 100)}%"></i></div>
      ${g.vote_attempt > 1 ? html`<p class="note bad" style="margin-top:8px">Revote between ${joinNames(players.filter((p) => g.vote_candidates?.includes(p.id)).map((p) => p.name))}</p>`
        : g.vote_number === 2 ? html`<p class="note" style="margin-top:8px">Second vote. ${out?.name} is already out.</p>` : nothing}
      <div class="stack" style="margin-top:12px;gap:8px">
        ${tally.length ? tally.map(({ p, n, from }) => html`<div class="panel"><div class="spread" style="align-items:center"><b>${p.name}${bad.includes(p.id) ? html` <small class="bad">imposter</small>` : nothing}</b><span class="display" style="font-size:26px">${n}</span></div><div class="fine" style="color:var(--muted)">From ${from.map((x) => x.name).join(', ')}</div></div>`)
          : html`<p class="note">No picks yet.</p>`}
      </div>` : whoStarts(g)}
    <div class="foot">
      ${voting ? html`<p class="fine" style="margin-bottom:10px">${voters.some((p) => p.gm) ? 'Your vote is locked in.' : `You've seen the ${g.imposter_count === 2 ? 'imposters' : 'imposter'}, so you're not voting.`}</p><div class="btn off mid">Waiting for everyone to lock in</div>`
        : html`<div class="two">${button('redline mid', 'Word said', () => ask('wordSaid'))}${button('white mid', 'Open the vote', openVote, 'open')}</div>`}
      <p class="fine">Want to play the next game?<br>Turn off game master in the lobby.</p>
      <div class="quiets"><button type="button" class="quiet" @click=${() => ask('stop')}>Stop this game</button></div>
    </div>
  </main>`;
}
