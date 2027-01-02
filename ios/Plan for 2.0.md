# On the way to 2.0

Everything here is built on the `beta-crunch` branch. Each part goes out as its own pre-release as soon as it works, so it can be tried on a real iPhone. The stable version stays 1.8.0 until 2.0.

| Version | What's in it | State |
|---|---|---|
| 1.9.0 | Up Next removes exactly the song you swiped | done |
| 1.9.1 | **Siri** (songs, artists, playlists, "my top song", likes), **songs by their lyrics**, **places** and the **map in Replay**, **photo lyric cards** | done, to be tried on a real iPhone |
| 1.9.2 | **Up Next** stays still while music plays | done |
| 1.9.3 | **Edit in Up Next**, lyrics of Atmos versions on time, a shorter menu | done |
| 1.9.4 | A card with what's new, New Year confetti, `****` gets bleeped | done |
| 1.9.5 | **Lyrics follow the singer**, and bleeps with them | done, to be tried on real songs |
| 1.9.6 | Atmos intro first, then listening | went out with 1.9.7 |
| 1.9.7 | **Drop at midnight** with a countdown, **time capsule** | done |
| 1.9.8 | **Record scratch** over swears, lyrics on time from the first line, calm scrolling | done, to be tried |
| 1.9.9 | A shorter scratch | done |
| 1.9.10 | **The music doesn't stop by itself:** less work in the background, Bluetooth comes back, and a list of reasons | done, to be tried over some days |
| 1.9.11 | **Only the music in the background:** listening moves to the open app and to the charger at night, less memory, hardly a gap between songs | done, to be tried over some days |
| 1.9.12 | **3D covers** in the player and on the lock screen, expanded lock screen picture as an experiment | first version, being tuned |
| 1.9.13 | Lock screen covers ahead of time on the charger, faster, and expanded by a model | first version, being tuned |
| 1.9.14 | The screen stays on with lyrics, stronger 3D movement | first version |
| 1.9.15 | All lyrics fine-tuned on the charger, clean edges, less work when opening | first version |
| 1.9.16 | Living covers: water, sky and leaves move, as an experiment | first version |
| 1.9.17 | No hard edges in 3D covers, faster fine-tuning on the charger | first version |
| 2.0.0 | Public and stable, only after the owner says go | |

## How each part works

**Siri.** iOS 27 has a category for music apps (`.audio` in App Intents). Siri hands the app what was asked for, the app looks in its own library and answers. That works without naming the app, and it doesn't need a paid developer account. On iOS 16 to 26 the sentence has to include the app's name ("Play my top song in Simple Player").

**Lyrics.** The `.lrc` files next to the songs are searched on the phone. Half-remembered words are fine: it looks for the line that shares the most words in the same order.

**Places.** Off until it's switched on. One reading per song, rounded to about 100 meters, and never while nothing plays. It's kept in the listening history on the iPhone. A button forgets all of it.

**The map.** Dots grow with listening time. Shared pictures show towns, never the exact spot, so nobody posts their home address by accident.

**Photo cards.** The camera opens inside the app. The bottom of the picture blurs and darkens gradually and the words sit on top. The grading takes its colors from the album cover, with a slider for how strong.
