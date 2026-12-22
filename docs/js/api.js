// Talks to Supabase: signs this phone in, and calls the game functions.
import { SUPABASE_URL, SUPABASE_KEY } from '../config.js';

export const db = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, {
  auth: { storageKey: 'imposter-phone', detectSessionInUrl: false },
  global: { fetch: impatientFetch },
});

// On bad signal a request can hang for minutes. Give up after 10 seconds, so the app can try again.
function impatientFetch(url, options = {}) {
  const stop = new AbortController();
  setTimeout(() => stop.abort(), 10e3);      // does nothing to an answer that has already arrived
  return fetch(url, { ...options, signal: stop.signal });
}

let signingIn = null;
db.auth.onAuthStateChange((event) => { if (event === 'SIGNED_OUT') signingIn = null; });

// Every phone gets an anonymous sign-in the first time it joins or starts a room.
export function signIn() {
  signingIn ??= (async () => {
    const { data } = await db.auth.getSession();
    if (data.session) return data.session.user.id;
    const made = await db.auth.signInAnonymously();
    if (made.error) throw friendly(made.error);
    return made.data.user.id;
  })().catch((e) => { signingIn = null; throw e; });
  return signingIn;
}

export async function signedInAlready() {
  const { data } = await db.auth.getSession();
  return !!data.session;
}

// Runs one game function. Answers with its {status: ...}, or throws an error with a message to show.
export async function call(name, args = {}) {
  await signIn();
  let { data, error } = await db.rpc(name, args);
  if (error && signInIsDead(error)) {
    await db.auth.signOut({ scope: 'local' });
    signingIn = null;
    await signIn();
    ({ data, error } = await db.rpc(name, args));
  }
  if (error) throw friendly(error);
  return data;
}

// Runs one read. Same errors as call().
export async function read(query) {
  const { data, error, count } = await query.retry(false);   // the app does its own retrying
  if (error) throw friendly(error);
  return count ?? data;
}

// The sign-in this phone remembers no longer exists, so it needs a new one.
function signInIsDead(error) {
  return ['PGRST301', 'PGRST303'].includes(error.code)
    || (error.code === '23503' && /user_id|created_by/.test(error.message));
}

function friendly(error) {
  const out = new Error();
  out.code = error.code || '';
  out.offline = /fetch|network|load failed|abort/i.test(error.message || '');
  if (out.offline) out.message = "Can't reach the game. Check your connection and try again.";
  else if (error.status === 429 || /rate limit/i.test(error.message)) out.message = 'Lots of new phones at once. Wait a minute, then try again.';
  else if (['P0001', '42501'].includes(error.code) && !/permission denied/.test(error.message)) out.message = error.message;
  else out.message = 'Something went wrong. Try again.';
  return out;
}
