import { s, update, game, playersOf, votersOf, isGameMaster, ballot, nameOf, pick, lockIn, markAway } from '../game.js';
import { html, nothing, bar, button, plural, joinNames } from '../ui.js';
import { ask } from './card.js';

export const voteCount = (votes, id) => votes.filter((v) => v.target_id === id).length;
const initial = (name) => [...name.trim()][0]?.toUpperCase() ?? '?';

export const lockedMeter = (voters, votes) => {
  const n = votes.filter((v) => v.locked_at).length;
  return html`<div class="spread note"><span role="status">${n} of ${voters.length} locked in</span><span>Filled = locked in</span></div>
    <div class="meter"><i style="width:${Math.round((n / voters.length) * 100)}%"></i></div>`;
};

export function vote() {
  const g = game(), players = playersOf(g), votes = ballot(g), voters = votersOf(g, votes), gm = voters.find((p) => p.gm);
  const mine = votes.find((v) => v.voter_id === s.me), locked = !!mine?.locked_at && !!mine.target_id, away = !!mine?.locked_at && !mine.target_id;
  const candidates = players.filter((p) => (g.vote_candidates ? g.vote_candidates.includes(p.id) : p.voted_out_in === null));
  const revote = g.vote_attempt > 1, duel = revote && candidates.length === 2;
  const open = voters.filter((p) => !p.me && !votes.find((v) => v.voter_id === p.id)?.locked_at);
  const f = (s.form.vote ??= { away: false });

  const row = (c) => {
    const for_ = voters.filter((p) => votes.some((v) => v.voter_id === p.id && v.target_id === c.id));
    const picked = mine?.target_id === c.id;
    const tag = c.me ? "You can't vote for yourself" : picked ? (locked ? 'Your vote, locked' : 'Your pick') : '';
    const initials = html`<span class="voters" aria-hidden="true">${for_.map((p) => html`<span class=${`voter${p.me ? ' me' : ''}${votes.find((v) => v.voter_id === p.id).locked_at ? ' in' : ''}`}>${initial(p.name)}</span>`)}</span>`;
    const name = c.me && !duel ? `${c.name} (you)` : c.name;
    return html`<button type="button" class=${(duel ? 'duel' : 'suspect') + (c.me ? ' me' : '')} ?disabled=${c.me || locked} aria-pressed=${picked} aria-label=${`${name}, ${plural(for_.length, 'vote')}`} @click=${() => pick(c.id)}>
      ${duel ? html`<span class=${'display' + (name.length > 9 ? ' long' : '')}>${name}</span><small>${tag}</small>${initials}<span>${plural(for_.length, 'vote')}</span>`
        : html`<span>${name}${tag ? html`<small>${tag}</small>` : nothing}</span>${initials}<span class="count">${for_.length || ''}</span>`}</button>`;
  };

  const before = revote ? ballot(g, g.vote_number, g.vote_attempt - 1) : [];
  const tied = revote ? voteCount(before, candidates[0]?.id) : 0;
  const out = players.find((p) => p.voted_out_in !== null);

  return html`
  <main class="screen">
    ${bar(revote ? 'Revote · tied players only' : g.imposter_count === 2 ? `Vote ${g.vote_number} of 2 · most votes is out` : 'Vote · most votes is out')}
    ${revote ? html`<div class="panel red" role="status" style="margin-top:18px;color:var(--pink);font-size:15px;font-weight:600">${
        g.vote_attempt > 2 ? 'Tied again: keep debating, then vote' : `Tie: ${joinNames(candidates.map((c) => c.name))} had ${plural(tied, 'vote')} each`}</div>` : nothing}
    <h1 style="font-size:${duel ? 46 : 42}px;margin-top:18px">${
      duel ? `${candidates[0].name} or ${candidates[1].name}?` : revote ? 'Vote again' : g.vote_number === 2 ? "Who's the second?" : "Who's the imposter?"}</h1>
    <p class="lead" style="margin-top:8px;font-size:15px">${
      revote ? `Everyone votes again, between the ${candidates.length === 2 ? 'two' : candidates.length} of them. Keep debating until you're sure.`
      : g.vote_number === 2 ? `${out?.name ?? 'Someone'} is out. Roles stay hidden, so keep debating and pick someone else.`
      : "Tap a name. Change it as the debate goes, then lock it in."}</p>
    ${away ? html`<div class="panel red" role="status" style="margin-top:12px"><span class="note">You were marked away. Tap a name if you're back.</span></div>` : nothing}
    ${duel ? html`<div class="two" style="margin-top:20px">${candidates.map(row)}</div><div style="margin-top:16px">${lockedMeter(voters, votes)}</div>`
      : html`<div style="margin-top:14px">${lockedMeter(voters, votes)}</div><div class="suspects">${candidates.map(row)}</div>`}
    ${gm ? html`<p class="note" style="margin-top:12px">${gm.me ? "You're the game master, so nobody can vote for you." : `${gm.name} is the game master. They vote, but nobody can vote for them.`}</p>` : nothing}
    ${f.away && open.length ? html`<div class="chips" style="margin-top:12px;align-items:center"><span class="note">Gone home? Mark away:</span>
      ${open.map((p) => html`<button type="button" class="chip away" @click=${() => markAway(p.id)}>${p.name}</button>`)}</div>` : nothing}
    <div class="quiets" style="margin-top:6px">
      ${open.length ? html`<button type="button" class="quiet" aria-expanded=${f.away} @click=${() => { f.away = !f.away; update(); }}>Someone left? Mark them away</button>` : nothing}
      ${isGameMaster(g) ? html`<button type="button" class="quiet" @click=${() => ask('seeAll')}>See ${g.imposter_count === 2 ? 'the imposters' : 'the imposter'}</button>` : nothing}
      <button type="button" class="quiet" @click=${() => ask('stop')}>Stop this game</button>
    </div>
    <div class="foot stay" style="padding-top:20px">
      ${locked ? html`<div class="btn off" role="status" style="background:var(--panel);color:var(--text)">Locked in. Waiting for ${voters.length - votes.filter((v) => v.locked_at).length} more…</div>`
      : mine?.target_id ? button('red', `Lock it in: ${nameOf(mine.target_id)}`, lockIn, 'lock')
      : html`<div class="btn off">Pick someone to lock in</div>`}
    </div>
  </main>`;
}
