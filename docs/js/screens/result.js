import { s, update, game, playersOf, votersOf, ballot, nameOf, deal, backToLobby, judge, undoJudge, lobby } from '../game.js';
import { html, nothing, bar, button, plural, joinNames } from '../ui.js';
import { voteCount } from './vote.js';
import { ask } from './card.js';

const number = () => (s.number ? `Game ${s.number}` : 'Game');
const label = (p) => (p.gm ? `${p.name} (game master)` : p.me ? `${p.name} (you)` : p.name);

// Who won, and why. HOUSE_RULES.md has the table this follows.
function verdict(g) {
  const bad = playersOf(g).filter((p) => g.revealed_imposters?.includes(p.id));
  const caught = bad.filter((p) => p.voted_out_in !== null), free = bad.filter((p) => p.voted_out_in === null);
  const thief = bad.find((p) => p.steal_result === 'right'), wrong = bad.filter((p) => p.steal_result === 'wrong');
  const names = joinNames(bad.map((p) => p.name)), two = bad.length > 1, plain = joinNames(caught.map((p) => p.name));
  const out = { bad, caught, free };
  if (g.ended_by === 'word_said') return { ...out, title: two ? 'Imposters win' : 'Imposter wins', text: 'Someone said the secret as their clue, so the game ended there. No vote this time.', won: true };
  if (thief) return { ...out, title: two ? 'Stolen! Imposters win' : 'Stolen! Imposter wins', text: `${thief.name} was caught but guessed the secret.`, won: true };
  const guess = wrong.length ? ` ${joinNames(wrong.map((p) => p.name))} guessed wrong.` : g.steal_enabled || !caught.length ? '' : ' Steal was off for this game.';
  if (!free.length) return { ...out, title: 'Crew wins', text: (two ? `${names} were the imposters, and you voted out both.` : `${names} was the imposter, and you voted them out.`) + guess };
  if (caught.length) return { ...out, title: 'One got away', text: `${names} were the imposters. You caught ${plain}, but ${free[0].name} got away and wins.${guess}` };
  return { ...out, title: two ? 'Imposters win' : 'Imposter wins', text: two ? `${names} were the imposters, and you voted out neither.` : `${names} was the imposter, and you voted out someone else.` };
}

export function result() {
  const g = game(), v = verdict(g), said = g.ended_by === 'word_said', two = v.bad.length > 1;
  const status = (p) => (v.won ? (p.voted_out_in !== null ? 'Caught · still wins' : said ? (two ? 'Wins' : 'Got away · wins') : 'Wins') : p.voted_out_in !== null ? 'Caught · loses' : 'Got away · wins');
  const canDeal = lobby().filter((m) => !m.is_game_master).length >= 3;
  return html`
  <main class="screen">
    ${bar(`${number()} · result`)}
    ${said ? html`<span class="tag" style="margin-top:26px">The word was said</span>` : nothing}
    <h1 style="font-size:${v.title.length > 14 ? 56 : 68}px;line-height:0.95;margin-top:${said ? 14 : 22}px">${v.title}</h1>
    <p class="lead" style="margin-top:8px">${v.text}</p>
    <div class="two outcome" style="margin-top:20px">
      <div class="panel"><div class="fine">The secret</div><div class="display">${g.revealed_word}</div></div>
      <div class="panel hot"><div class="fine">${two ? 'The imposters' : 'The imposter'}</div>
        ${v.bad.map((p) => html`<div class="display">${p.name}</div><div class="fine" style="margin-top:4px">${status(p)}</div>`)}</div>
    </div>
    ${said ? html`<p class="note" style="margin-top:18px;padding:14px 16px;border-radius:16px;border:1px solid var(--faint-line)">With two imposters, both win when the word is said. Saying it during the debate doesn't count.</p>` : whoVoted(g)}
    <div class="foot stay"><div class="two">${button('line mid', 'Back to lobby', backToLobby)}${canDeal ? button('red mid', 'Play again', deal, 'deal') : html`<div class="btn off mid">Need 3 players</div>`}</div></div>
  </main>`;
}

function whoVoted(g) {
  const players = playersOf(g), rounds = [];
  for (const v of [1, 2]) for (let a = 1; ballot(g, v, a).length; a++) rounds.push({ v, a, votes: ballot(g, v, a), last: !ballot(g, v, a + 1).length });
  const outBefore = (r) => players.filter((p) => p.voted_out_in !== null && p.voted_out_in < r.v).map((p) => p.id);
  const title = (r) => (rounds.length === 1 ? 'Who voted for whom'
    : [g.imposter_count === 2 && (r.v === 1 ? 'First vote' : 'Second vote'), r.a > 1 ? 'Revote' : g.imposter_count === 1 && 'First vote'].filter(Boolean).join(' · ') + (r.last ? '' : ' (tie)'));
  return rounds.map((r) => {
    const voters = votersOf(g, r.votes);
    const got = players.map((p) => ({ p, n: voteCount(r.votes, p.id) }));
    const none = got.filter((x) => !x.n && r.a === 1 && !outBefore(r).includes(x.p.id)), away = voters.filter((p) => r.votes.some((v) => v.voter_id === p.id && !v.target_id));
    const from = (id) => voters.filter((p) => r.votes.some((v) => v.voter_id === p.id && v.target_id === id));
    const chips = (list) => html`<div class="chips">${list.map((p) => html`<span>${label(p)}</span>`)}</div>`;
    return html`<h2 class="big" style="margin:24px 0 10px">${title(r)}</h2>
      ${got.filter((x) => x.n).sort((a, b) => b.n - a.n).map(({ p, n }) => {
        const out = r.last && p.voted_out_in === r.v;
        return html`<div class=${'group' + (out ? ' out' : '')}><div class="spread" style="align-items:baseline"><b>${label(p)}</b><span class=${'note' + (out ? ' bad' : '')}>${plural(n, 'vote')}${out ? ' · out' : ''}</span></div>${chips(from(p.id))}</div>`;
      })}
      ${none.length ? html`<div class="group"><div class="spread"><b>No votes</b><span class="note">${plural(none.length, 'player')}</span></div>${chips(none.map((x) => x.p))}</div>` : nothing}
      ${away.length ? html`<div class="group"><div class="spread"><b>Didn't vote</b><span class="note">marked away</span></div>${chips(away)}</div>` : nothing}`;
  });
}

// ------------------------------------------------------------------ the steal
const caughtPanel = (g, now) => {
  const v = verdict(g), votesFor = (p) => { const last = Math.max(...s.votes.filter((x) => x.vote_number === p.voted_out_in).map((x) => x.attempt)); return voteCount(ballot(g, p.voted_out_in, last), p.id); };
  return html`<div class="stack" style="margin-top:22px">${v.bad.map((p) => html`<div class="panel hot spread" style="align-items:center;opacity:${now && p !== now && p.id !== now.id ? 0.6 : 1}">
    <div style="min-width:0"><div class="fine">${v.bad.length > 1 ? 'An imposter' : 'The imposter'}</div><div class="display" style="font-size:36px;margin-top:4px">${p.name}</div></div>
    <div class="note" style="flex:none;text-align:right">${p.voted_out_in === null ? 'Got away' : html`Caught in the vote<br>${p.steal_result === 'wrong' ? 'Guessed wrong' : plural(votesFor(p), 'vote')}`}</div></div>`)}</div>`;
};
const isCrew = (g) => g.players.some((p) => p.member_id === s.me) && !g.revealed_imposters.includes(s.me);

export function steal() {
  const g = game(), v = verdict(g), now = v.caught.find((p) => !p.steal_result);
  if (!now) return nothing;
  const before = v.caught.find((p) => p.steal_result);
  return html`
  <main class="screen">
    ${bar(`${number()} · steal is on`)}
    ${caughtPanel(g, now)}
    <h1 style="font-size:50px;margin-top:26px">${now.me ? 'You get one guess' : `${now.name} gets one guess`}</h1>
    <p class="lead">${now.me ? 'Say the secret out loud.' : `${now.name}, say the secret out loud.`} One try, and for a name it has to be the full name.</p>
    <div class="panel" style="margin-top:22px;border:1px dashed var(--line)">
      <div class="fine">The secret</div>
      <div aria-hidden="true" style="display:flex;gap:8px;margin:10px 0"><i style="height:22px;width:110px;border-radius:4px;background:var(--faint-line)"></i><i style="height:22px;width:90px;border-radius:4px;background:var(--faint-line)"></i></div>
      <div class="fine" style="font-size:14px">Hidden until the guess is judged</div>
    </div>
    <div class="foot">
      ${isCrew(g) ? html`<p style="margin-bottom:10px;font-size:15px;font-weight:600;text-align:center">Crew, was the guess right?</p>
        <div class="two">${button('white', 'Wrong', () => judge(now.id, false), 'judge')}${button('red', 'Right', () => judge(now.id, true), 'judge')}</div>
        <p class="fine">Right means the ${v.bad.length > 1 ? 'imposters steal' : 'imposter steals'} the win.</p>
        ${before ? html`<div class="quiets"><button type="button" class="quiet" @click=${() => undoJudge(before.id)}>Tapped wrong for ${before.name} by mistake? Undo</button></div>` : nothing}`
      : html`<div class="btn off" role="status">Waiting for the crew to judge it</div>`}
      <div class="quiets"><button type="button" class="quiet" @click=${() => ask('stop')}>Stop this game</button></div>
    </div>
  </main>`;
}

export function stolen() {
  const g = game(), v = verdict(g), judged = v.bad.find((p) => p.steal_result === 'right') ?? v.caught.findLast((p) => p.steal_result);
  return html`
  <main class="screen">
    ${bar(`${number()} · steal is on`)}
    ${caughtPanel(g)}
    <div role="status"><h1 style="font-size:58px;line-height:0.95;margin-top:26px">${v.title}</h1><p class="lead">${v.text}</p></div>
    <div class="panel" style="margin-top:22px"><div class="fine">The secret</div><div class="display" style="margin-top:6px;font-size:44px">${g.revealed_word}</div></div>
    <div class="foot">
      ${isCrew(g) && judged ? html`<div class="quiets"><button type="button" class="quiet" @click=${() => undoJudge(judged.id)}>Tapped the wrong one? Undo</button></div>` : nothing}
      ${button('red mid', 'See who voted for whom', () => { s.sawSteal = g.id; update(); })}
    </div>
  </main>`;
}
