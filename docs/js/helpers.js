// Icons and wording shared by the game and the admin page.
import { html, nothing, svg } from '../lib/lit-html.js';
export { html, nothing };

const icon = (size, stroke, body) => html`<svg aria-hidden="true" width=${size} height=${size} viewBox=${`0 0 ${size} ${size}`} fill="none" stroke="currentColor" stroke-width=${stroke} stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;
export const icons = {
  back: icon(18, 2, svg`<path d="M11 3L5 9l6 6"/>`),
  next: icon(20, 2, svg`<path d="M8 4l6 6-6 6"/>`),
  tick: icon(20, 2.4, svg`<path d="M4.5 10.5l3.5 3.5 7.5-8"/>`),
  box: icon(14, 2.4, svg`<path stroke="#111114" d="M3 7.5l2.6 2.6L11 4.5"/>`),
  cross: icon(16, 2, svg`<path d="M3 3l10 10M13 3L3 13"/>`),
  add: icon(18, 2.2, svg`<path d="M9 3.5v11M3.5 9h11"/>`),
  search: icon(18, 1.8, svg`<circle cx="8" cy="8" r="5"/><path d="M12 12l3.5 3.5"/>`),
  pencil: icon(18, 1.8, svg`<path d="M12.5 3.5l2 2L6 14H4v-2z"/>`),
  bin: icon(18, 1.8, svg`<path d="M3.5 5h11M7 5V3.5h4V5M5 5l.8 9.5h6.4L13 5"/>`),
  plus: icon(16, 2, svg`<path d="M8 2v12M2 8h12"/>`),
  sliders: icon(16, 1.8, svg`<path d="M2 4h12M2 8h12M2 12h12"/><circle cx="5" cy="4" r="1.6" fill="#111114"/><circle cx="11" cy="8" r="1.6" fill="#111114"/><circle cx="7" cy="12" r="1.6" fill="#111114"/>`),
  share: icon(18, 2, svg`<path d="M9 2.5v9M5.5 6L9 2.5 12.5 6"/><path d="M3.5 10v4.5h11V10"/>`),
  list: icon(22, 2, svg`<path d="M4 6h14M4 11h14M4 16h9"/>`),
  round: icon(34, 2.2, svg`<path d="M27 12a11 11 0 1 0 1.5 8"/><path d="M28 5v7h-7"/>`),
  finger: html`<svg aria-hidden="true" width="64" height="64" viewBox="0 0 64 64" fill="none" stroke="#ff4a52" stroke-width="2.4" stroke-linecap="round"><path d="M20 50c-3-5-4-11-4-18 0-9 7-16 16-16s16 7 16 16c0 4 0 8-1 11"/><path d="M26 54c-2-6-3-13-3-22 0-5 4-9 9-9s9 4 9 9c0 9-1 16-3 21"/><path d="M32 32c0 9-1 17-4 24"/><path d="M38 40c0 5-1 10-2 14"/></svg>`,
};

// Codes ignore capitals, spaces, accents and emoji.
export const cleanCode = (text) => String(text).normalize('NFD').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 40);

// "karaoke night" goes in as "Karaoke night". Spellings like iPhone and eBay stay as typed.
export const capital = (text) => { const t = text.trim(); return /^\S*\p{Lu}/u.test(t) ? t : t.replace(/^[^\p{L}\p{N}]*\p{Ll}/u, (start) => start.toUpperCase()); };

export const submit = (fn) => (e) => { e.preventDefault(); fn(); };
export const plural = (n, one, many = one + 's') => `${n} ${n === 1 ? one : many}`;
export const joinNames = (names) => names.length < 3 ? names.join(' and ') : names.slice(0, -1).join(', ') + ' and ' + names.at(-1);

export function lastGame(at) {
  if (!at) return 'no games yet';
  const then = new Date(at), hours = (Date.now() - then) / 3600e3, days = Math.round(hours / 24);
  if (hours < 12) return 'last game tonight';
  if (hours < 36) return 'last game yesterday';
  if (days < 14) return `last game ${days} days ago`;
  if (days < 60) return `last game ${Math.round(days / 7)} weeks ago`;
  return 'last game in ' + then.toLocaleDateString('en-GB', { month: 'long', ...(days > 330 && { year: 'numeric' }) });
}
