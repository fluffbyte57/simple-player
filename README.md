# Simple Player

A small, no-fuss music player for the songs on your own computer. It shows what quality they really are, and plays Dolby Atmos in 3D.

**[Download for Windows](../../releases/latest)** · **[Mac beta](../../releases/tag/mac-v1.0.0-beta.1)** (code on the [`mac` branch](../../tree/mac))

## What it does

- **Quality at a glance**: format, bit depth, sample rate and bitrate, and whether each song is Lossless, Hi-Res Lossless or Lossy
- **Dolby Atmos**: shows which songs have it and plays them (E-AC-3 with JOC, in `.m4a`, `.ec3` or `.eac3`), rendered for headphones or speakers
- **3D room**: see where each sound is around your head, live
- **Fancy Atmos**: the room in full screen, with the album cover, a visualizer, and an icon guessing what each sound is
- **Lyrics**: shown and followed when there's an `.lrc` file with the same name next to the song
- **Playlists**: plain `.m3u8` files in `Music\Playlists`
- Search, shuffle, repeat, media keys

It plays ALAC, FLAC, WAV, MP3, AAC, WMA and Dolby Digital Plus. No music is included.

## Windows

Needs 64-bit Windows. Made and tested on Windows 11; Windows 10 should work but is untested. Download `SimplePlayer.exe` from [Releases](../../releases/latest) and open it; there's nothing to install. Dolby songs also need Microsoft's free [.NET 10 runtime](https://dotnet.microsoft.com/download/dotnet/10.0).

The app isn't signed, so Windows may warn you the first time. Choose **More info**, then **Run anyway**.

### Build it yourself

It builds with the C# compiler that comes with Windows, plus the .NET 10 runtime:

```powershell
powershell -ExecutionPolicy Bypass -File src\build.ps1
```

## Credits and terms

Atmos decoding uses [Cavern](https://github.com/VoidXH/Cavern) by [VoidXH](https://en.sbence.hu). Its [licence](lib/Cavern%20licence.md) applies to anything that includes it: free to share, but it may not be sold or carry ads.

Not affiliated with Dolby or Apple. Dolby Atmos is a trademark of Dolby Laboratories; AirPods Max is a trademark of Apple Inc.
