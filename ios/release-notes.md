**This is a beta.** It's one of the steps on the way to 2.0, so something may not work yet. The stable version is [1.8.0](https://github.com/fluffbyte57/simple-player/releases/tag/ios-v1.8.0). Install it over the app you have: your music, playlists, pins and listening history stay.

**New in 1.9.17**
- **No more hard edges in 3D covers.** When something moves aside, color and brightness now flow in from what's really around that spot, and it's never rougher than the background next to it. Gaps, like between two flames, are see-through now, so the background behind them stays where it is.
- **What was hidden fits better:** behind a cup you see the spoon, and behind the spoon the table.
- **Lyrics for your whole library are fine-tuned faster** on the charger, with shorter breaks as long as the iPhone stays cool.
- **Covers you've just seen are back at once,** for example when you go back a song. The graphics chip also only works as hard as the movement needs.
- All covers are made once more for this.

**From 1.9.16**
- **Another experiment: living covers.** A model recognizes water, sky, trees, grass and flowers in a cover. Then water ripples and clouds drift, in the player and on the lock screen. Leaves only get a breath of wind. Water is also matched by its colors in that very picture, so trees and boats next to it stay where they are. Everything else stays still, and covers without any of these look like before. It's off. Turn it on under **Settings > Simple Player > Living covers**, then open the app once. It makes the app about 30 MB bigger.
- **3D covers look better:** drawn covers with plain colors stay calm instead of bending, thin things like towers and branches don't wobble, and edges are cleaner.
- **Expanded covers** no longer show ghosts of the picture at the top and bottom.

**From 1.9.15**
- **Lyrics for all your songs are fine-tuned on the charger.** With the app open, it listens to every song that has lyrics, one after the other, after the covers are done. The bar says "Fine-tuning lyrics". A song you play comes first. If you leave, it goes on next time.
- **Expanded covers have clean edges.** The model used to leave grey smudges at the very top and bottom.
- **Opening the app is less work:** lists are only drawn again and files only written when something changed.
- If the iPhone gets too warm, 3D covers stand still until it has cooled down. If a lock screen video can't be made in the first format, a second one is tried.

**From 1.9.14**
- **The screen stays on while you look at lyrics.** As soon as you leave them, it can turn off again as usual.
- **3D covers move more,** in the player and on the lock screen. They also come slowly towards you: what's near grows more than what's far. All covers are made once more for this.

**From 1.9.13**
- **Moving covers should be on the lock screen sooner.** The graphics chip draws the video directly now, and the app starts on it right when a song begins, also for the next four songs.
- **All covers ahead of time:** when the iPhone is charging and the app is open, it works through all your songs, the most played ones first. A bar says "Indexing thumbnails and optimizing for better performance". The screen stays on until it's done. If you stop it, it goes on next time where it was. Songs of one album share a picture, so they're only done once.
- **If you locked the iPhone before a cover was ready,** it's finished the next time you open the app.
- **"Expand on lock screen" invents what goes on** above and below the cover now, with a second model, instead of mirroring it. Still an experiment, and it makes the app about 55 MB bigger.

**From 1.9.12**
- **3D covers.** A small model on the Neural Engine works out what's near and what's far in a cover. Then the picture moves as if it had space in it, with the music and with how you hold the iPhone. It's in the player, and on the lock screen with iOS 26 or newer. It stands still when the music is paused.
- **Experiment: expand the cover on the lock screen.** Instead of melting into colors, the picture goes on above and below and gets softer and softer. It's off. Turn it on under **Settings > Simple Player > Expand on lock screen**, then open the app once.
- Everything is worked out on your iPhone, once per cover, and only while the app is open. You can turn 3D covers off in the same place. They rest in Low Power Mode and with Reduce Motion.
- This is the first version. Some covers will look better than others, and flat drawings or text may bend a little.

**From 1.9.11**
- **With the iPhone locked, the app now does almost nothing but play music.** Everything for the screen stops: the clock, the lyrics, the cat, the 3D room. It looks at the time once a second instead of forty times.
- **Listening to the singer never happens behind your music any more.** It was by far the heaviest part. Now it only runs while the app is open, and at night while the iPhone is charging and nobody uses it. The songs you play most come first, and a song that was interrupted goes on where it was. **Settings > Simple Player > At night** shows what it did.
- **Less of a gap between two songs.** The next one is opened ahead of time, and the app asks iOS for a little patience in between, so it isn't put to sleep while it's quiet for a moment.
- **Less memory** in the background, and less work for the record scratch, the sleep timer, crossfade and the lock screen picture.
- The part at night hasn't been tried on a real iPhone yet. iOS decides when it runs.
- Nothing was removed. A song you've never opened the app with may bleep a little less exactly until it has been listened to.

**From 1.9.10**
- **The music shouldn't stop by itself any more.** Listening to the singer kept the iPhone very busy, also with the screen locked, and every skipped song added another round. iOS closes apps that do that. Now it's one song at a time, with long breaks in the background.
- **Bluetooth:** if the headphones or the car lose the connection and come back within 20 seconds, the music carries on.
- **Calls and alarms:** the music carries on more reliably afterwards, and stays quiet if it was paused before.
- **If it does stop,** the app writes down why, also when the headphones paused it (AirPods do that when they think you took them off, or when they switch to your Mac): **Settings > Simple Player > If the music stops**, and "Why it stopped.txt" in the Simple Player folder in Files.

**From 1.9.9**
- **The record scratch is short and snappy.** It lasts about as long as the swear itself. Before, it ran on for a moment on both sides.

**From 1.9.8**
- **A record scratch instead of the beep.** The moment right before the swear goes back and forth, as if somebody holds the record, so it always fits the song. If you want the beep back: **Settings > Simple Player > Sound**. It's less than half as loud now and fades in and out.
- **No more beeps where nobody swears.** The iPhone sometimes misheard a word and beeped it. A swear that isn't written down is only bleeped now when it sits in a real gap between two words that were heard.
- **Swears inside a word,** like "batshit", are starred out in the lyrics too.
- **Lyrics are on time from the first line.** The app used to listen to the whole song before it used any of it. Now the beginning is ready after a few seconds.
- **Scrolling in the lyrics doesn't throw you back any more** while your finger is moving. They go back to the line being sung after 7 seconds of rest, or when you tap a line.
- The check of Atmos intros in the background gets to the end now, also when you open and close the app a lot.
- No more black stripes next to a sealed time capsule.

**From 1.9.7**
- **Drop at midnight:** on December 31, play a song, tap **... > Drop at midnight** and pick the moment that should hit when the new year begins. The app starts the song just in time. Keep it open.
- **A countdown** in the last minute of the year, and then the confetti.
- **Time capsule,** in Replay: put a song and a note away until December 31. The cat sits on it, and you can't read it before that.

**From 1.9.6**
- **Dolby Atmos songs with a longer intro:** the app measures the intro first and only then listens to the singer. In 1.9.5 it could do that the wrong way around and remember the wrong times. Those songs are listened to again.

**From 1.9.5**
- **Lyrics follow the singer.** The app takes the voice out of the song once and listens for when each word really starts, instead of guessing from the line. On iOS 26 and newer the iPhone's own speech recognition helps. It takes a moment the first time you play a song, and everything stays on your iPhone.
- **Bleeps land better,** because they use those times. Where a word can't be heard clearly, the beep is a little longer.
- **A swear that's sung but missing from the lyrics** is bleeped too, if the iPhone recognizes it.
- You can turn this off under **Settings > Simple Player > Fine-tune lyrics**. It waits while karaoke is on, in Low Power Mode and below 20% battery.

**From 1.9.4**
- **Hidden swears are bleeped too:** `****` in a lyrics file now counts as one. Songs like that also get their E.
- **A card shows what's new** the first time you open the app after an update.
- **Happy New Year!** Keep the app open at midnight, or open it on January 1.

**From 1.9.3**
- **Edit in Up Next works.** The red buttons used to twitch in and out while music played. The cause was the song's clock: it redrew the whole player ten times a second. Now only the progress bar listens to it, which also saves some battery.
- **Lyrics of Dolby Atmos songs are on time.** Atmos versions often have a longer intro than the stereo version the lyrics were made for. If you have both, the app compares them once and moves the lyrics. That happens by itself after you open the app.
- **Lyric timing** under **...** moves the lyrics of a song earlier or later by hand.
- **The ... menu fits on the screen again.** Crossfade has a menu of its own.

**From 1.9.2**
- **Up Next stays still now.** While music played, the player behind it kept redrawing the list right under your finger, so swiping a song away was jumpy. The list is a screen of its own now.

**From 1.9.1**

**Siri**
- "Play my top song in Simple Player", "Shuffle my music in Simple Player", "Like this song in Simple Player". Songs, artists and playlists work by name.
- **On iOS 27 with the new Siri** the app also signs up as a music app, so "Play Paper Boats" should be enough. Siri decides which music app it uses, and it learns from what you play. The first few times, saying the name helps.
- **Songs by their lyrics:** "Play the song that goes ...". Half-remembered is fine. It needs an `.lrc` file next to the song. Without the new Siri, say "Find a song by its lyrics in Simple Player" and it asks how it goes.
- The search box in Songs finds lyrics too.
- If Siri plays the wrong thing, **Settings > Simple Player** shows what it asked the app for.

**Places** (off until you switch it on, in Replay)
- Remembers where you listened to each song. **... > Where I played it** shows one song, **Replay > Places** shows all of them.
- **A map in your Replay:** the longer you listened somewhere, the bigger the dot. Shared pictures are zoomed out, so they don't show your address.
- One reading per song, rounded to about 100 meters, only on your iPhone. "Forget all places" removes everything. For music with the screen locked, choose **Always** when iOS asks.

**Your own photo on a lyric card**
- Pick **Photo**, take a picture in the app or choose one. It gets softer towards the words.
- Two sliders: **Blur**, and **Album colors**, which leans the colors of your picture towards the cover. All the way left is off.

**Install it from your computer** (a free Apple ID is enough)
1. Download `SimplePlayer.ipa` below.
2. Get a sideloading tool, such as [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io), and connect your iPhone with a cable.
3. Open the `.ipa` in the tool, sign in with your Apple ID and install. These tools aren't made by Apple, so you may prefer a spare Apple ID.
4. On the iPhone: turn on **Settings > Privacy & Security > Developer Mode**, and trust your Apple ID under **Settings > General > VPN & Device Management**.

With a free Apple ID the app stops opening after 7 days. Install it again the same way and your music stays.

**Add your music**
- From Windows: open the **Apple Devices** app (or iTunes), pick your iPhone, open **Files**, and drag songs into **Simple Player**. Bring the `.lrc` files along for lyrics.
- On the iPhone: tap **+** in the app and pick songs or folders from Files.

No music is included. The cover models are [Depth Anything V2 Small](https://huggingface.co/apple/coreml-depth-anything-v2-small), [LaMa](https://huggingface.co/cuberone/LaMa-CoreML-INT8) and [DETR](https://huggingface.co/apple/coreml-detr-semantic-segmentation), all under the Apache 2.0 licence. The karaoke model is [UVR-MDX-NET Inst HQ 3](https://huggingface.co/gyoom/UVR-MDX-CoreML) by Kimberley Jensen and Anjok07, under the MIT licence. Contains [Cavern](https://github.com/VoidXH/Cavern) by [VoidXH](https://en.sbence.hu); this app may be shared for free but not sold.
