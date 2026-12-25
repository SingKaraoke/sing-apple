# Le Grand Show protocol

A third mode beside karaoke and "La Suite !": Le Relais, Battle, Blind test, and the whole evening in teams. The Mac
runs everything; screens draw `LiveState.show` and send answers. All additions are optional fields and new message
types.

## State

`LiveState.mode` may be `"show"`. `LiveState.showResumable` (bool) is always sent by Macs that know the show: `true`
when a game set aside can be picked up. `LiveState.show` is a `ShowState` while a game is on. During an evening's
"La Suite !" segment `mode` is `"quiz"` and `show` stays: screens draw the quiz, and the evening goes on after it.

Singing games (relay, battle, solo) use the ordinary `nowPlaying`, lyrics and pitch routes for the song on stage.

| `ShowState` field | meaning |
| --- | --- |
| `gameID`, `kind` (`relay`, `battle`, `blind`, `evening`) | the game started |
| `segment` (`battle`, `relay`, `blind`, `ensemble`, `solo`) | what is played now |
| `phase`, `phaseStartedAt`, `timerEndsAt?` | `lobby`, `title`, `countdown`, `singing`, `question`, `buzzed`, `reveal`, `singOffer`, `singNext`, `results`, `scoreboard`, `ceremony`, `gameOver`, `suspended`; dates on the Mac's clock |
| `players` (`id`, `name`, `emoji?`, `colorHex`, `singerID?`, `padID?`, `micSourceID?`, `teamID?`), `teams` (`id`, `name`, `colorHex`) | two to four teams, or none; colours are never pink or blue |
| `micless`, `sharedMic` | players without a mic of their own; one mic passed on |
| `singers` | who is on stage for a solo |
| `song?` | the song of a singing game, never set by a blind test |
| `ranking`, `teamRanking` | `ShowRank`: `id`, `name`, `colorHex`, `points`, `place` |
| `relay?` | `current?`, `next?` (only once announced), `chain`, `bestChain`, `points`, `lives`, `maxLives`, `elimination`, `out`, `last?` |
| `battle?` | `voices` (duet part by player), `silent` (players left out) |
| `blind?` | see below |
| `evening?` | `segments` (`id`, `kind`, `teamID?`, `done`, `skipped`, `finale`), `index`, `board`, `gained`, `trophies?` |
| `event?`, `paused`, `suspended` | live status |

A relay turn is `index`, `playerIDs`, `startMs`, `endMs`, `kind` (`solo`, `all`, `duel`).

`blind`: `index`, `total`, `kind` (`layers`, `riff`, `intro`, `helium`, `missingWords`), `mode` (`choices`, `buzzer`),
`aloud`, `layer?` (0 drums … 3 voice), `layerPoints?`, `value`, `choices?` (`id`, `title`, `detail?`), `line?`,
`lineSong?`, `answered`, `buzzed?`, `lockedOut`, `streaks`, and only from the reveal: `correct`, `answer`, `song`,
`gained`, `singer?`, `doubled?`, `words?`.

**The answer never leaves the Mac before `reveal`**: not in the state, `nowPlaying`, toasts, nor through the lyrics,
melody and artwork routes, which answer 404 for every song while a question is open.

`showScores` (Mac to pad, about 4 times a second in a battle): `ranking`, `teamRanking`. A live battle queued as a
karaoke song (`enqueue` with `liveBattle: true`) sends it too, and `LiveState.liveBattle` holds the latest.

## Pad to Mac

| type | data | who |
| --- | --- | --- |
| `showStart` | `ShowSetup`: `kind`, `players`, `teams`, `songID?`, `elimination?`, `blindKinds?`, `questions?`, `answer?`, `minutes?`, `seed?` | host, or guests with `privacy.guestsControlLive` |
| `showResume` | `{}` | same |
| `showJoin` | `playerID?`, `singerID?`, `name?`, `teamID?` | anyone; new players only in the lobby or a blind test |
| `showLeave` | `playerID` | the player's device, or a host |
| `showTeam` | `playerID`, `teamID` | same, before the game starts |
| `showAnswer` | `choice`, `playerID?`, `index?` | the player's device |
| `showBuzz` | `at?` (ms, the press on the Mac's clock), `playerID?`, `index?` | same |
| `showJudge` | `right` | host: a spoken answer |
| `showSing` | `yes`, `playerID?` | the player offered to sing |
| `showControl` | `command`: `start`, `pause`, `resume`, `skip`, `replay`, `next`, `end` | host; `start` and `next` also for live-control guests |
| `showProgram` | `action` (`move`, `remove`, `replace`, `add`), `segmentID?`, `toIndex?`, `kind?` | host |

`GET /v1/show/library` returns `ShowLibrary`: `ready` (songs per question kind), `songs`, `preparing`.

## Rules

- **Teams**: a team scores the average of its members who played.
- **Relais**: passages of 1 to 3 whole lines. The next singer is told 3 s before their line, or during the previous
  line when there is no gap. Only their mic is heard, from 300 ms before to 300 ms after. A turn passes on coverage and
  pitch (easy 35/25 %, normal 50/40 %, hard 65/60 %); a failed one costs a life; no life left ends the song. Players
  and teams are ranked on their average per turn. Elimination: everyone left sings as often in each stage, the least
  accurate leaves, a line together follows, and the last two finish side by side.
- **Battle**: 10,000 points spread over every second of melody of the part to sing: full on the note, half within
  twice the tolerance, a tenth elsewhere. In a duet song each side sings and is judged on its own part.
- **Blind test**: `layers` is worth 1000, 700, 400, 200 as instruments come in; other kinds fall from 1000 to 200
  over the answer time. From the second right answer in a row, +100 per answer (500 at most). Buzzers: the earliest
  press wins, 150 ms being left for others on their way; wrong is out for the question and the music goes on. The
  quickest right answer with a mic may sing the next line: right doubles the question, wrong keeps it.
- **Le Grand Show**: each segment gives 10, 6, 4, 2 show points by rank; a solo up to 10 by its own score; the last
  segment counts double. Saved after each segment.
