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
| `quizChooseTheme` | `{"themeID"}` | the playing player's pad, or a host |
| `quizGuess` | `{"words":[...], "playerID"?}` | the player's pad (or a host) |
| `quizEditWord` | `{"index", "text", "playerID"?}` | same |
| `quizResing` | `{"playerID"?}` | same: clears the words and listens again |
| `quizLock` | `{"playerID"?}` | same; a host without `playerID` locks everyone |
| `quizJoker` | `{"kind", "playerID"?}` | same; `kind`: `deuxMots`, `initiales`, `reecoute` |
| `quizFinale` | `{"play": true}` | the player's pad or a host: `false` banks the score |
| `quizOverride` | `{"playerID", "index", "correct"}` | host only (referee) |
| `quizControl` | `{"command"}` | host; `next` also for live-control guests. `pause`, `resume`, `skip`, `replay`, `end`, `next` |
| `quizClaim` | `{"playerID"}` | any pad: takes a player that has no tablet yet |

`playerID` may be left out when the pad answers for exactly one current player. A pad may answer only for players
whose `padID` is its own or empty; a host pad may answer for anyone.

`QuizSetup`: `format` (`parcours`, `duel`, `ensemble`, `entrainement`), `players` (`QuizPlayer`), optional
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
| `phase`, `phaseStartedAt` | `intro`, `board`, `songReveal`, `playing`, `approach`, `stopped`, `answering`, `locked`, `suspense`, `reveal`, `outcome`, `playOut`, `finaleOffer`, `duelNext`, `gameOver`, `suspended`; the time is on the Mac's clock |
| `currentPlayerIDs` | who answers this round (all players in `ensemble`) |
| `levels`, `ladder` (`level`, `theme?`, `right?`), `levelIndex`, `round` | progress |
| `themes` (`id`, `name`, `kind`, `symbol`, `count`), `chosenThemeID?` | the board |
| `song?` (`id`, `title`, `artist`, `year?`, `hasArtwork`, `palette?`) | only from `songReveal` on |
| `lines?`, `blankLineIndex?`, `clock?` (`positionMs`, `at`, `running`) | the lyrics before the blank (never the blank itself) and the song clock |
| `blank?` (`wordCount`, `letterCounts`, `masks`, `startMs`, `hints`) | the shape of the missing words; `hints` (`index`, `text`, `kind` `word` or `initial`) come from jokers |
| `guesses` (`words`, `locked`, `lockedAt?`, `secondsToLock?`) | by player; in `ensemble` other players' words are `•` until the reveal |
| `verdicts?`, `expectedWords?` | only from `reveal` on |
| `revealedCount` | words revealed so far; screens flip slots `0..<revealedCount` |
| `roundPoints?` | points of the round, from `outcome` |
| `jokersLeft` (by player: `deuxMots`, `initiales`, `reecoute`; 99 = unlimited) | |
| `timerEndsAt?` | answer timer, when `answerSeconds` > 0 |
| `finaleOffered`, `inFinale`, `title?`, `winnerIDs?`, `champion?` (`playerID`, `name`, `colorHex?`, `singerIDs`, `streak`, `bestStreak`), `duelWords?`, `challengeAvailable?` | finale and duel |
| `paused`, `suspended`, `listening` (by player), `recognition?` (`available`, `locale?`, `typingOnly`, `installing?` 0…1) | live status |
| `event?` (`kind`, `playerID?`, `text`, `at`) | a short line for the TV: a joker, a referee call |

The answers never leave the Mac before `reveal`.

## Timing on screens

Like the score show, screens animate from `phaseStartedAt` and the clock offset measured at connection
(`GET /v1/info` → `time`). The lyric clock is `clock.positionMs + (now + offset − clock.at)` while `running`.

- `suspense` lasts 2 to 5 s (seeded); screens dim and push in slowly.
- `reveal`: the Mac raises `revealedCount` word by word (0.7 s apart with `revealPace` `suspense`, a longer wait before
  the last; all at once with `quick`). Right words turn green `#7BE07B`, wrong or empty ones amber-red `#FF7A45` with
  the expected word under them in gold `#FFC145`.
- `outcome`: a gold sweep and a short spark burst when right (the score show's particles, seeded with
  `"<gameID>-<round>"`), then calm.

## QuizSettings

`levels` [10,20,30,40,50], `wordsByLevel` (keys `"10"`…`"50"` and `"finale"`, each `[min, max]`), `leadInSeconds` 40,
`answerSeconds` 0, `playOutSeconds` 20, `strictness` `fair` (`strict`, `fair`, `lenient`), `showLetterCount` true,
`showLiveGuessOnTV` true, `jokers` {1, 1, 1}, `finale` true, `championChallenge` true, `partyRounds` 8,
`partialPoints` false, `avoidRepeatsDays` 30, `languages` [], `soundsVolume` 0.8, `tapeStop` true, `holdToLock` true,
`revealPace` `suspense`, `spotlights` true, `switchAfterSong` false. Missing fields decode to these defaults.
