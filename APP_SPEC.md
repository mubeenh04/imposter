# Imposter app: what we're building

Design decisions from the interview on 2026-12-20. The game rules themselves are in HOUSE_RULES.md.

## Platform and look

- A website the group opens from a link (e.g. in WhatsApp). No install, works on iPhone and Android, and it can be added to the home screen like an app.
- Dark and sneaky: spy-thriller feel, dark screens, bold type, a hint of red.
- Target: playable over the holidays, so the first version stays lean.
- You'll make small tweaks (text, starter words), not logic changes, so the code stays simple and those bits live in obvious places.

## Rooms and players

- One lasting room per friend group, each with its own code and link. Anyone can create a room. A room stays until the admin deletes it.
- Whoever starts the room picks its code, so it can be the name of your WhatsApp group. The app suggests one from the room name. Two rooms can't share a code.
- Codes ignore capitals, spaces, punctuation, accents and emoji: "Friday Lot 🎲" and "fridaylot" open the same room. A code needs 3 to 40 letters or numbers.
- The link ends in the code. After the room is created, only the admin can change its code. The old code and link then stop working, and phones already in the room stay in.
- A group name is easier to guess than a random code. Someone who guesses it could join, see the names and play, but never see the word lists or anyone's card.
- Each room keeps a list of its regulars: tap your name, or add yourself if you're new. Your phone remembers you after that.
- The home page and Join a room both list the rooms this phone has joined. One tap rejoins as the same name, with no code. On a new phone, use the code or link and tap your name.
- You can change your own name from the lobby. Only the admin can rename or remove anyone else on the list.
- Tapping your name puts you in tonight's lobby, and you stay in across games until you leave. People only get into the lobby from their own phone. Anyone can take out someone who has gone home.
- After 12 hours with no activity the lobby empties itself, and a half-played game is marked abandoned. Names, words and history stay.
- There's no host: anyone can tap any game button (Deal, open the vote, Word said, Play again).
- The admin is you, signed in with Google. Only the admin can delete rooms, change a room's code, or see the word lists and add, fix, move, copy or remove words.

## Word lists

- Every room has one inside-joke list of its own.
- Shared lists (Films, TV, Music, Celebrities, Games, and so on) are open to every room. They start with a built-in set of global hits for people born in the early 2000s, so nothing older than that. Those starter words live only in the database, not in this public repository, where players could read them.
- Anyone can add a word to their room's list or to a shared list. Only the admin can create a new shared list.
- Adding is blind: once a word is in, only the admin can see it. If you add a duplicate, the app tells you.
- The first letter of an added word is made a capital, so "karaoke night" goes in as "Karaoke night". Spellings like iPhone stay as typed, and so does anything the admin edits.
- The admin can add words to any list from the admin page, one or many at a time, and move or copy words between any two lists, including from one room's inside jokes to another's.
- Each room ticks the lists it uses (its own plus any shared ones) in its settings. Anyone can change that between games.
- A played word is scratched off for that room only; other rooms can still get it. A copy of that word on another list counts as played there too, so it can't come up twice in the same room.

## How a game runs

1. **Deal.** The app picks an unplayed secret from the room's lists and scratches it off. It also picks the imposters (1 for up to 11 players, 2 from 12) and a random first player.
2. **Your card.** Press and hold to see your secret, or "You're the imposter"; let go and it hides. Peek again any time. All cards look the same from across the room.
   - **Veto.** Under every card is "Don't know it? Veto the word". It asks you to confirm, then deals again for everyone: new secret, new imposters, new first player. It works until the vote opens.
   - Every other phone hides its card and says who vetoed ("Priya vetoed the word"), with a button to see the new card.
   - The imposter's phone has the same button, so the screens look alike. If they confirm, only their own phone says there's nothing to veto.
   - The vetoed word is scratched off for that room, and the app never shows it to the imposter.
   - If two people veto at once, only the first counts, so the new word isn't thrown out by accident.
   - If the lists have run out, or fewer than 3 players are left, everyone goes back to the lobby instead.
3. **Clue laps.** Every phone shows who starts ("Sam starts. Clockwise, 2 laps."). The clues themselves are said out loud.
4. **Word said.** If someone says the secret as their clue, anyone taps Word said and confirms, and the imposters win.
5. **Debate and vote.** After the laps, anyone opens the vote. Everyone taps a suspect on their phone. Picks show live on every screen and can change as the debate goes, until you tap **Lock it in**.
   - When everyone has locked in, most votes is out. A tie means a revote between the tied players, again until it breaks.
   - With 2 imposters a second vote follows straight away, and the first person voted out can't be picked again.
   - If someone has left, anyone can mark them away so the vote can finish. Picking a name undoes it if they're back.
   - No roles show until all the votes are done.
6. **Result.** One screen: the imposters, who was caught, the secret, who won, and who voted for whom.
   - With the steal on and an imposter caught, the secret stays hidden at first. Each caught imposter says a guess out loud, and a crew member taps Right or Wrong. One right guess is enough. A wrong tap can be undone until the next deal. Then the full result.
7. **Play again** deals a new game to everyone still in the lobby.

## Game master mode

For someone who wants to be involved without playing.

- The game starts with the game master typing in the secret.
  - If it's on one of the room's lists, it's scratched off there.
  - If not, it's added to the room's own list, already marked as played.
- The app still picks the imposters and the first player.
- The game master sees only the word, with a toggle to also see the imposters.
- The game master votes like everyone else, but nobody can vote for them. Turning on the toggle costs them their vote in that game, because they'd know the answer. A vote they've already locked in still counts.
- If a player vetoes the word, the game master is told who and types another. Everyone else waits. The game master can't veto their own word.
- Otherwise the game runs exactly like a normal one. The game master gives no clues.

## Room settings

- Which lists the room uses.
- Steal rule on or off.

## Defaults I chose (not discussed)

- Someone volunteers as game master from the lobby and stays game master until they switch back to playing.
- The game master doesn't count towards the 12 players needed for 2 imposters.
- You can't vote for yourself.
- There's no limit on vetoes. A vetoed deal doesn't count as a game, and anyone who joined the lobby since is dealt into the new one.
- A phone that's in the game being played can't switch to another name until the game ends, so nobody can peek at a friend's card.
- Tapping a name another phone is using tonight asks "is that you?" first. The other phone is then asked who it is.
- Anyone can stop a game that's stuck, from the bottom of the screen. It asks first, and the game ends with no result.
- Someone who arrives mid-game waits in the lobby and is dealt into the next one.
- If a phone loses signal it says so and keeps trying. Reloading, or coming back later, returns you to the same place in the game.
- On the admin page, removing, moving or copying words can be undone for a few seconds. A word that's already on the list you're moving or copying to isn't added twice. Deleting a room or removing a name asks first.
- The word counts in room settings don't move during a game, so they can't hint at the category.
- When a room has played every word in its lists, the app says so and offers to put the played words back in.
- Duplicates are checked against the list you're adding to and the shared lists.
- Because adding is blind, a typo in a word can only be fixed by the admin.

## Left out

Scoring, timers, turn tracking and typed clues.

## How it's built

- The website is a small, plain front end in the `docs` folder, hosted free on GitHub Pages. That needs a public GitHub repository; the code holds no secrets, and the room lists live in the database.
- Supabase (free plan) is the backend: the database, live updates between phones, and Google sign-in for the admin.
- Cards are dealt on the server, and each phone only ever receives its own card, so nobody can dig the imposters out of the page.
- Supabase's free plan can pause a project after a week without use, so a small weekly scheduled ping keeps it awake.

## Build order

1. Everything needed on game night: rooms, lobby, dealing, cards, voting, result, word lists, starter lists, game master mode.
2. The admin screen (delete rooms, manage words). It isn't needed to play, so it can follow if the Google setup isn't done in time.
