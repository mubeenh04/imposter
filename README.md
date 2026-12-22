# Imposter

A party game for groups in the same room. Everyone gets the secret word on their phone, except the imposter.

Once GitHub Pages is on, the game lives at **https://mubeenh04.github.io/imposter/**

- [HOUSE_RULES.md](HOUSE_RULES.md): the rules we play by
- [APP_SPEC.md](APP_SPEC.md): what the app does, screen by screen
- `docs/`: the website
- `supabase/`: the database, the game functions and their tests

## Changing things

Edit a file on GitHub and commit to `main`. The site updates by itself within a few minutes.

| To change | Open |
| --- | --- |
| The words on a screen | `docs/js/screens/`: one file per screen, such as `lobby.js` or `card.js` |
| Colours | The list at the top of `docs/style.css` |
| Words on any list | The admin page, not this repository. The words are kept out of here so players can't read them. |

Only change the text between tags or quotes. Leave anything that looks like `${...}` as it is.

## Setting it up

**1. Turn on the website.** In this repository: Settings > Pages > Source: "Deploy from a branch" > Branch: `main`, folder: `/docs` > Save.

**2. Let phones in.** In Supabase: Authentication > Sign In / Providers > turn on "Allow anonymous sign-ins". Phones then join with no sign-up. Supabase allows 30 new phones an hour from one Wi-Fi network; phones it already knows don't count.

**3. Google sign-in for the admin.** This is only for the admin page; the game works without it.

1. In the [Google Cloud console](https://console.cloud.google.com/), make a project, fill in the consent screen, then create an OAuth client ID of type "Web application". Under "Authorised redirect URIs" add `https://cyamwkpeesbrlumjzlmx.supabase.co/auth/v1/callback`.
2. In Supabase: Authentication > Sign In / Providers > Google. Turn it on and paste in the client ID and secret. The secret goes there and nowhere else.
3. In Supabase: Authentication > URL Configuration > Redirect URLs. Add `https://mubeenh04.github.io/imposter/admin.html`.
4. Open the [admin page](https://mubeenh04.github.io/imposter/admin.html) and sign in once. It says "Not the admin".
5. In Supabase: Authentication > Users, find your Google account and copy its user ID. Then in the SQL Editor run `insert into public.admins (user_id) values ('paste-the-id-here');` and reload the admin page.

## Good to know

- `docs/config.js` holds the address and public key of the database. Both are meant to be public. The database decides what each phone may see, and a phone only ever receives its own card.
- Supabase's free plan pauses a project after about a week without use. Open its dashboard and press Restore to wake it.
- `supabase/tests/run.sh` tests the rules and game functions on a throwaway local Postgres. It never touches the real project.
- To try the site on your own computer: `python3 -m http.server --directory docs`, then open http://localhost:8000. It uses the real database.
- The site needs no build step. The two libraries it uses are copied into `docs/lib`, with their licences.
