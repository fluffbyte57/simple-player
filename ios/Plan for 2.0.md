# On the way to 2.0

Everything here is built on the `beta-crunch` branch. Each part goes out as its own pre-release as soon as it works, so it can be tried on a real iPhone. The stable version stays 1.8.0 until 2.0.

| Version | What's in it | State |
|---|---|---|
| 1.9.0 | Removing songs from Up Next works properly | done |
| 1.9.1 | **Siri:** play songs, artists, albums, playlists, Liked, "my top song"; Play Next, like, add to a playlist | |
| 1.9.2 | **Siri knows lyrics:** "play the song that goes ...", and the search box finds lyrics too | |
| 1.9.3 | **Places:** remembers where you listen (only if you switch it on), and shows it for each song | |
| 1.9.4 | **The map in Replay:** dots for where you listened the most | |
| 1.9.5 | **Photo lyric cards:** take a picture in the app, lyrics fade into it, colors matched to the album with a slider | |
| 1.9.6 to 1.9.8 | Fixes from trying it out | |
| 1.9.9 | Last check before 2.0 | |
| 2.0.0 | Public and stable, only after the owner says go | |

## How each part works

**Siri.** iOS 27 has a category for music apps (`.audio` in App Intents). Siri hands the app what was asked for, the app looks in its own library and answers. That works without naming the app, and it doesn't need a paid developer account. On iOS 16 to 26 the sentence has to include the app's name ("Play my top song in Simple Player").

**Lyrics.** The `.lrc` files next to the songs are searched on the phone. Half-remembered words are fine: it looks for the line that shares the most words in the same order.

**Places.** Off until it's switched on. One reading per song, rounded to about 100 meters, and never while nothing plays. It's kept in the listening history on the iPhone. A button forgets all of it.

**The map.** Dots grow with listening time. Shared pictures show towns, never the exact spot, so nobody posts their home address by accident.

**Photo cards.** The camera opens inside the app. The bottom of the picture blurs and darkens gradually and the words sit on top. The grading takes its colors from the album cover, with a slider for how strong.
