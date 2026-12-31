# Simple Player

A simple music player for the songs on your computer. Open it, and your music is there.

**[Download for Windows](../../releases/latest)** · **[Download for Mac](../../releases/tag/mac-v1.1.3)** · **[Download for iPhone](../../releases/tag/ios-v1.4.4)**

> **Windows is on a break.** For now, the focus is on Mac and iPhone, so the Windows version won't get new features or fixes for a while. You can still download it, and it keeps working.

![Simple Player showing a song list with the quality of each song, the 3D room and lyrics](docs/player.png)

## What you get

- **The real quality of every song.** Format, bit depth and sample rate, and whether it's lossless.
- **Dolby Atmos that sounds like Atmos.** In 3D on headphones, with a room that shows where each sound is.
- **Lyrics that follow along,** if there's an `.lrc` file next to the song.
- **Playlists, search, shuffle and repeat.** Nothing to set up, no account, no ads.

Plays ALAC, FLAC, WAV, MP3, AAC and Dolby Atmos (`.m4a`, `.ec3`, `.eac3`).

### Fancy Atmos

One click puts the room in full screen, with the album cover and a visualizer.

![Fancy Atmos: a full-screen 3D room with a head wearing headphones and an icon for each sound](docs/fancy-atmos.png)

<sub>The songs, covers and lyrics in these pictures are made up.</sub>

## Install

**Windows:** download `SimplePlayer.exe` and open it. If Windows warns you, choose **More info**, then **Run anyway**. Atmos songs also need Microsoft's free [.NET 10 runtime](https://dotnet.microsoft.com/download/dotnet/10.0).

**Mac (macOS 13 or later):** download the zip, open it, and move Simple Player to Applications. The first time, macOS blocks it: go to **System Settings > Privacy & Security** and choose **Open Anyway**. It hasn't been tried with real Atmos songs yet.

**iPhone (iOS 16 or later):** it isn't in the App Store, so you install the `.ipa` from your computer with a free Apple ID. The [download page](../../releases/tag/ios-v1.4.4) has the steps. With a free Apple ID you need to install it again every 7 days; your music stays.

The warnings on Windows and Mac appear because the app isn't signed with a paid developer account.

## Use it

1. It opens your Music folder. To use another one, click **Change music folder**.
2. Double-click a song to play it. Right-click songs to add them to a playlist.
3. For lyrics, put an `.lrc` file with the same name next to the song.

## Where to get music

No music is included. These stores sell files you can keep:

- **Lossless:** [Bandcamp](https://bandcamp.com), [Qobuz](https://www.qobuz.com), [HDtracks](https://www.hdtracks.com)
- **Dolby Atmos:** [Immersive Audio Album](https://immersiveaudioalbum.com). Look for MP4 versions; MKV files don't play here.

## Build it yourself

**Windows** (needs the .NET 10 runtime): `powershell -ExecutionPolicy Bypass -File src\build.ps1`

**Mac** (needs Xcode and the .NET 10 SDK, on the [`mac` branch](../../tree/mac)): `bash mac/build.sh`

## License

The code is under the [MIT License](LICENSE).

Atmos decoding uses [Cavern](https://github.com/VoidXH/Cavern) by [VoidXH](https://en.sbence.hu), which has [its own terms](lib/Cavern%20licence.md). The copy here is version 2.1 plus three of its later changes, [built from its source](.github/workflows/cavern.yml). Because of those, the app as a whole can be shared for free but not sold.

Not affiliated with Dolby or Apple.
