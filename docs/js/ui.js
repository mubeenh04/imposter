// Small pieces every screen uses.
import { s, update } from './game.js';
import { html, nothing, icons } from './helpers.js';
export * from './helpers.js';

export const bar = (right) => html`<div class="bar"><a class="brand" href="#" aria-label="Imposter, home page"><i></i>Imposter</a><span>${right}</span></div>`;
export const back = (href, text) => html`<a class="backlink" href=${href}>${icons.back}${text}</a>`;
export const loading = (text) => html`<div class="screen" style="align-items:center;justify-content:center;gap:18px"><div class="loading"><i></i></div><p class="note" role="status">${text}</p></div>`;

export const button = (look, text, onTap, name) => html`<button type="button" class=${'btn ' + look} aria-busy=${s.busy.has(name)} @click=${onTap}>${text}</button>`;
export const toggle = (label, on, onTap, off = false) => html`<button type="button" class="switch" role="switch" aria-checked=${on} aria-label=${label} ?disabled=${off} @click=${() => onTap(!on)}></button>`;

// What's typed on a screen, kept until you leave it.
export const form = (name, start) => (s.form[name] ??= { ...start });
export const typing = (f, key, then) => (e) => { f[key] = e.target.value; then?.(); update(); };

// A sheet that slides up from the bottom. Esc or the phone's back gesture closes it.
export const closeSheet = () => { s.sheet = null; update(); };
export const sheet = (title, body, close = closeSheet) => html`<dialog aria-labelledby="sheet-title" @cancel=${(e) => { e.preventDefault(); close(); }}><h2 id="sheet-title" tabindex="-1">${title}</h2>${body}</dialog>`;

export async function copy(text, f, key) {
  try { await navigator.clipboard.writeText(text); f.copied = key; }
  catch { f.copied = 'failed'; }
  update();
  setTimeout(() => { f.copied = ''; update(); }, 2500);
}
