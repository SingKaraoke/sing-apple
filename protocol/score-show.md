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

Tier from the grade: S = legend (gold rays and glow, 6 firework shells, gold rain), A = fireworks (3 shells),
B or no score = bright (rays, confetti cannons), C and D = gentle (burst only).

The show is busy only while the score arrives. Sparks, glitter and flares are gone by t ≈ 4.5, rays fade out between
5.25 and 6.75, the last firework shell is out by about 9 s and the confetti (fired once from the bottom corners on the
burst) falls out by 9 s. Afterwards only a still glow stays behind the score. Sparks, glitter and firework shells are
spheres in 3D, projected with a camera at 1400·scale: nearer particles are bigger and brighter.

Randomness must match across platforms: `seed` = FNV-1a 32-bit of the UTF-8 entry id; `rnd(i, k)` =
lowbias32(seed + i·0x9E3779B9 + k·0x85EBCA6B) / 2³², all in wrapping 32-bit unsigned arithmetic, where
lowbias32(x) = x ^= x>>16; x *= 0x7FEB352D; x ^= x>>15; x *= 0x846CA68B; x ^= x>>16.
See `ScoreShow.swift` for every particle formula; Android's `ScoreShow.kt` copies them.

A tablet shows its own detailed score when `details` has an entry for its `padID` (or its singer), otherwise the shared result.
The tablet's show covers the whole screen and can be closed by a tap once the details are in (t ≥ 4.5).
