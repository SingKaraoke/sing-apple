# La Suite ! (lyrics quiz) protocol

The Mac runs the quiz; pads and TVs only draw `LiveState.quiz` and send answers. All additions are optional fields
and new message types: older pads ignore them, and older Macs never send them.

## Modes

`LiveState.mode`: `"karaoke"`, `"quiz"` or absent. `LiveState.quizResumable` (bool) is always sent by Macs that know
the quiz, so a pad reads an absent `mode` as:

- `quizResumable` present: no mode chosen yet, show the full-screen mode picker;
- `quizResumable` absent: an older Mac, karaoke.

Settings: `SingSettings.quiz` (`QuizSettings`, below) and `system.askModeAtLaunch` (default true), `system.lastMode`
(default `"karaoke"`). Only host pads may change `askModeAtLaunch`.

## HTTP

| Method and path | Returns |
| --- | --- |
| `GET /v1/quiz/stats` | `QuizStats` |

`QuizStats`: `games`, `rounds`, `bestScore`, `bestScorer?`, `wordAccuracy` (0…1), `roundAccuracy` (0…1),
`longestStreak`, `streakHolder?`, `favouriteThemes` and `topPlayers` (`RankedName`), `jokersUsed`,
`averageSecondsToLock?`, `recent` (`QuizGameSummary`: `id`, `format`, `startedAt`, `players`, `winner?`, `rounds`,
`rightRounds`).

## Pad to Mac

Every message is `{"type": "...", "data": {...}}`.

| type | data | who |
| --- | --- | --- |
| `setMode` | `{"mode":"quiz"}` | host, or guests when `privacy.guestsControlLive` |
| `quizStart` | `QuizSetup` | same |
| `quizResume` | `{}` | same |
| `quizChooseTheme` | `{"themeID"}` | the playing player's pad, or a host; in `songChoice`, `"song-<songID>"` picks one of the two songs |
| `quizGuess` | `{"words":[...], "playerID"?}` | the player's pad (or a host) |
| `quizEditWord` | `{"index", "text", "playerID"?}` | same |
| `quizResing` | `{"playerID"?}` | same: clears the words and listens again |
| `quizLock` | `{"playerID"?}` | same; a host without `playerID` locks everyone |
| `quizJoker` | `{"kind", "playerID"?}` | same; `kind`: `deuxMots`, `initiales`, `reecoute` |
| `quizFinale` | `{"play": true}` | the finalist's pad or a host: `true` plays the next step ("Je continue"), `false` stops with the amount secured |
| `quizOverride` | `{"playerID", "index", "correct"}` | host only (referee) |
| `quizControl` | `{"command"}` | host; `next` also for live-control guests. `pause`, `resume`, `skip`, `replay`, `end`, `next` |
| `quizClaim` | `{"playerID"}` | any pad: takes a player that has no tablet yet |

`playerID` may be left out when the pad answers for exactly one current player. A pad may answer only for players
whose `padID` is its own or empty; a host pad may answer for anyone.

`QuizSetup`: `format` (`match`, `ensemble`, `entrainement`; `match` takes exactly two players, the holder is
whoever matches the stored champion, else the first), `players` (`QuizPlayer`), optional
`songID` (practice), and overrides for this game only: `levels`, `jokers`, `strictness`, `answerSeconds`, `finale`,
`partyRounds`, `seed`.

`QuizPlayer`: `id`, `name`, `emoji?`, `colorHex` (never pink or blue: the Mac picks distinct colours), `singerIDs`
(several for a team), `padID?` (the tablet that answers), `micSourceID?` (`phone-<padID>` or `input-<channel>`; empty
means the player's tablet mic when it streams, else the Mac's mic).

## Mac to pad

`quizTranscript` `{"playerID", "words":[...], "final"}`: what the recognizer hears, up to 8 times a second. In
`ensemble` it goes only to the player's own pad.

## QuizState

| field | meaning |
| --- | --- |
| `gameID`, `format`, `players`, `scores` (by player id) | the game |
| `phase`, `phaseStartedAt` | `intro`, `board`, `songChoice`, `roundIntro`, `songReveal`, `playing`, `approach`, `stopped`, `answering`, `locked`, `suspense`, `reveal`, `outcome`, `playOut`, `finaleOffer`, `duelNext`, `gameOver`, `suspended`; the time is on the Mac's clock |
| `currentPlayerIDs` | who answers this round (all players in `ensemble`) |
| `levels`, `round` | progress (`ladder`, `levelIndex` are left from older versions) |
| `themes` (`id`, `name`, `kind`, `symbol`, `count`, `points?`), `chosenThemeID?` | the board; match themes carry 10…50 |
| `stage?` (`themes`, `common`, `finale`), `holderID?`, `turn?` | match: the part being played, the title holder, the themes-round turn (0…3) |
| `songChoices?` | the two songs offered in `songChoice` |
| `turnOrder?`, `isolatedIDs?`, `segment?`, `segmentWords?`, `bellRang?` | shared song: who sings first and second, who is isolated (their tablet shows only "Vous êtes isolé, ne regardez pas"), the line being sung and the words of every line, the bell |
| `finaleStep?`, `finaleSecured?`, `finaleValues?`, `doubleOffered?` | finale: the step (5 = double or nothing), the total secured, the step totals [1000, 2000, 5000, 10000, 20000] |
| `banks?` | cagnotte by player id, carried between games by player key |
| `song?` (`id`, `title`, `artist`, `year?`, `hasArtwork`, `palette?`) | only from `songReveal` on |
| `lines?`, `blankLineIndex?`, `clock?` (`positionMs`, `at`, `running`) | the lyrics before the blank (never the blank itself) and the song clock |
| `blank?` (`wordCount`, `letterCounts`, `masks`, `startMs`, `hints`) | the shape of the missing words; `hints` (`index`, `text`, `kind` `word` or `initial`) come from jokers |
| `guesses` (`words`, `locked`, `lockedAt?`, `secondsToLock?`) | by player; in `ensemble` other players' words are `•` until the reveal |
| `verdicts?`, `expectedWords?` | only from `reveal` on |
| `revealedCount` | words revealed so far; screens flip slots `0..<revealedCount` |
| `roundPoints?` | points of the round, from `outcome` |
| `jokersLeft` (by player: `deuxMots`, `initiales`, `reecoute`; 99 = unlimited) | |
| `timerEndsAt?` | answer timer, when `answerSeconds` > 0 |
| `inFinale`, `title?`, `winnerIDs?`, `champion?` (`playerID`, `name`, `colorHex?`, `singerIDs`, `streak` = wins as holder, `bestStreak`, `cagnotte?`) | match result; `finaleOffered`, `duelWords?`, `challengeAvailable?` are no longer set |
| `paused`, `suspended`, `listening` (by player), `recognition?` (`available`, `locale?`, `typingOnly`, `installing?` 0…1) | live status |
| `event?` (`kind`, `playerID?`, `text`, `at`) | a short line for the TV: a joker, a referee call |

The answers never leave the Mac before `reveal`.

Old values (`parcours`, `duel` formats, unknown phases) decode as `match` and `intro`; a suspended game from an older
version that no longer decodes is closed rather than resumed.

## Le Match

1. Themes: five themes worth 10 (2 words), 20 (3), 30 (4–5), 40 (6–7), 50 (8–9). Holder first, then alternating;
   each pick offers two songs, the other is not played. Four turns. All right = the points, any error = 0. Only
   `replaysPerSong` replays (default 1 per song).
2. Shared song: the player behind sings first (challenger on a tie), the other is isolated. After the lead-in every
   line is a blank; each consecutive right word = 1 point, the first wrong word ends the turn. The second player sings
   the same song from the start and the bell (`quiz-bell`) rings as soon as their total passes the first's (a tie is
   enough for the holder); already ahead, they do not sing. Final totals, tie to the holder.
3. Winner: the holder keeps the title (wins + 1) or the challenger takes it (1). Stored: `quizChampion` and the
   cagnottes `quizBanks` (`[playerKey: points]`, key `name:<lowercase>` or `singers:<sorted ids>`).
4. Finale (winner only, `finale` on): one of two songs, five steps in it with 2–3, 3–5, 6–8, 9–12, 13–18 words
   securing 1 000, 2 000, 5 000, 10 000, 20 000 (totals). "Je m'arrête" / "Je continue" before each step after the
   first; an error keeps the last amount; one Initiales joker. With `doubleOrNothing`, a sixth blank (8–12 words)
   doubles the amount or loses it. The amount is added to the winner's cagnotte.

## Recognition

The song's language comes from its lyrics (`NLLanguageRecognizer`, confident ≥ 0.6, else the stored language). The
Mac prepares SpeechTranscriber for it (installing the model), else DictationTranscriber, else the on-device
SFSpeechRecognizer, else typing only (`recognition.typingOnly`). Listeners wait for that preparation. Lines without
spaces (Japanese, Chinese) are cut by NLTokenizer; words are compared through their Latin reading (romaji or pinyin
from CFStringTokenizer, `Any-Latin; Latin-ASCII` for other scripts).

## Timing on screens

Like the score show, screens animate from `phaseStartedAt` and the clock offset measured at connection
(`GET /v1/info` → `time`). The lyric clock is `clock.positionMs + (now + offset − clock.at)` while `running`.

- `suspense` lasts 2 to 5 s (seeded); screens dim and push in slowly.
- `reveal`: the Mac raises `revealedCount` word by word (0.7 s apart with `revealPace` `suspense`, 1.6 s before the
  last, then 1.8 s with the last word on screen before `outcome`; all at once with `quick`). On the shared song the
  reveal stops at the first wrong word (shown with the expected word) or at the word that rings the bell, so
  `revealedCount` may end below `wordCount`. Right words turn green `#7BE07B`, wrong or empty ones amber-red `#FF7A45` with
  the expected word under them in gold `#FFC145`.
- `outcome`: a gold sweep and a short spark burst when right (the score show's particles, seeded with
  `"<gameID>-<round>"`), then calm.

## QuizSettings

`levels` [10,20,30,40,50], `wordsByLevel` (keys `"10"`…`"50"` and `"finale"`, each `[min, max]`), `leadInSeconds` 40,
`answerSeconds` 0, `playOutSeconds` 20, `strictness` `fair` (`strict`, `fair`, `lenient`), `showLetterCount` true,
`showLiveGuessOnTV` true, `jokers` {1, 1, 1} (party game), `finale` true, `doubleOrNothing` true, `replaysPerSong` 1,
`commonMaxWords` 40, `partyRounds` 8,
`partialPoints` false, `avoidRepeatsDays` 30, `languages` [], `soundsVolume` 0.8, `tapeStop` true, `holdToLock` true,
`revealPace` `suspense`, `spotlights` true, `switchAfterSong` false. Missing fields decode to these defaults.
