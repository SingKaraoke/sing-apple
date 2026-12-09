# Score show

When a song ends, the TV and every tablet play the same show at the same moment. Nothing is streamed: each screen
draws it from `PerformanceResult.endedAt` (milliseconds on the Mac's clock), the clock offset measured at connection
(`GET /info` → `time`), and `entryID`. `settings.tv.immersiveReveal` turns it off everywhere.

`t` = now + clockOffset − endedAt, in seconds. The Mac's results jingle starts at t = 0.

| t     | what happens                                                           |
|-------|------------------------------------------------------------------------|
| 0     | screen dims, four spotlights sweep in from the corners, specks spiral in |
| 0.726 | first push of the jingle: spotlights and core pulse                    |
| 1.089 | second push, stronger                                                  |
| 1.452 | the jingle's hit: white flash, three shockwaves, 150 sparks, shake, the score lands with a spring |
| 1.55 → 3.6 | the score counts up (ease-out cubic) and its ring fills           |
| 3.75  | the grade stamps in (3× → 1×), second burst, tier effects start       |
| 4.1   | title, then comment at 4.4                                             |
| 4.5   | detail categories, 0.15 s apart                                        |
| 5.4 / 5.8 / 6.2 | badges / leaderboard / share QR                              |

Tier from the grade: S = legend (gold rays, fireworks every 0.55 s, gold rain, crown), A = fireworks (every 0.95 s),
B or no score = bright (rays, confetti), C and D = gentle (bubbles, floating notes, no confetti).

Randomness must match across platforms: `seed` = FNV-1a 32-bit of the UTF-8 entry id; `rnd(i, k)` =
lowbias32(seed + i·0x9E3779B9 + k·0x85EBCA6B) / 2³², all in wrapping 32-bit unsigned arithmetic, where
lowbias32(x) = x ^= x>>16; x *= 0x7FEB352D; x ^= x>>15; x *= 0x846CA68B; x ^= x>>16.
See `ScoreShow.swift` for every particle formula; Android's `ScoreShow.kt` copies them.

A tablet shows its own detailed score when `details` has an entry for its `padID` (or its singer), otherwise the shared result.
The tablet's show covers the whole screen and can be closed by a tap once the details are in (t ≥ 4.5).
