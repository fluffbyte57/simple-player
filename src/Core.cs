// File reading: tags, audio quality, lyrics, playlists. No UI in here.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
#if !MAC
using Windows.Foundation;
#endif

namespace SimplePlayer
{
    public class Track : INotifyPropertyChanged
    {
        public string FilePath { get; set; }
        public DateTime Modified { get; set; }
        public long Size { get; set; }

        public string Title { get; set; }
        public string Artist { get; set; }
        public string Album { get; set; }
        public int TrackNo { get; set; }
        public TimeSpan Duration { get; set; }

        public string Codec { get; set; }        // "ALAC", "FLAC", "AAC", ...
        public bool Lossless { get; set; }
        public bool Unreadable { get; set; }     // couldn't tell what is inside
        public int SampleRate { get; set; }      // Hz
        public int Bits { get; set; }            // bit depth, lossless only
        public int Channels { get; set; }
        public int Kbps { get; set; }
        public bool? Atmos { get; set; }         // null = the file doesn't say

        public bool HiRes { get { return Lossless && SampleRate > 48000; } }
        public string LosslessText { get { return HiRes ? "Hi-Res Lossless" : Lossless ? "Lossless" : Unreadable ? "Unknown" : "Lossy"; } }
        public string AtmosText { get { return Atmos == null ? "Unknown" : Atmos.Value ? "Yes" : "No"; } }
        public string TimeText { get { return Format(Duration); } }

        string RateText { get { return (SampleRate / 1000.0).ToString("0.###", CultureInfo.InvariantCulture) + " kHz"; } }

        // Short form for the song list.
        public string QualityText
        {
            get
            {
                if (Lossless && Bits > 0 && SampleRate > 0) return Codec + " " + Bits + "-bit / " + RateText;
                string name = Codec.Replace("Dolby Digital Plus", "DD+").Replace("Dolby Digital", "DD");
                return Kbps > 0 ? name + " " + Kbps + " kbps" : name;
            }
        }

        // Everything we know, for the now-playing bar.
        public string FullQualityText
        {
            get
            {
                var p = new List<string> { Codec };
                if (Lossless && Bits > 0) p.Add(Bits + "-bit");
                if (SampleRate > 0) p.Add(RateText);
                if (Kbps > 0) p.Add(Kbps + " kbps");
                if (Channels > 0) p.Add(Channels == 1 ? "Mono" : Channels == 2 ? "Stereo" : Channels == 6 ? "5.1" : Channels == 8 ? "7.1" : Channels + " ch");
                return string.Join("  ·  ", p);
            }
        }

        bool playing;
        public bool IsPlaying
        {
            get { return playing; }
            set
            {
                playing = value;
                var h = PropertyChanged;
                if (h != null) h(this, new PropertyChangedEventArgs("IsPlaying"));
            }
        }
        public event PropertyChangedEventHandler PropertyChanged;

        public static string Format(TimeSpan t)
        {
            return t.TotalHours >= 1 ? t.ToString(@"h\:mm\:ss") : t.ToString(@"m\:ss");
        }
    }

#if !MAC
    // Turns a Windows async call into a normal Task.
    public static class WinRt
    {
        public static Task<T> Wait<T>(IAsyncOperation<T> op)
        {
            var done = new TaskCompletionSource<T>();
            op.Completed = (o, status) =>
            {
                if (status == AsyncStatus.Completed) done.TrySetResult(o.GetResults());
                else if (status == AsyncStatus.Error) done.TrySetException(o.ErrorCode);
                else done.TrySetCanceled();
            };
            return done.Task;
        }
    }
#endif

    public static class Library
    {
        static readonly HashSet<string> Extensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { ".m4a", ".mp4", ".flac", ".mp3", ".wav", ".aac", ".wma", ".ogg", ".opus", ".ec3", ".eac3", ".ac3" };

        public static List<string> FindFiles(string folder)
        {
            var found = new List<string>();
            var todo = new Stack<string>();
            todo.Push(folder);
            while (todo.Count > 0)
            {
                string dir = todo.Pop();
                try
                {
                    found.AddRange(Directory.GetFiles(dir).Where(f => Extensions.Contains(Path.GetExtension(f))));
                    foreach (string d in Directory.GetDirectories(dir))
                        if ((File.GetAttributes(d) & FileAttributes.ReparsePoint) == 0) todo.Push(d);
                }
                catch (UnauthorizedAccessException) { }
                catch (IOException) { }
            }
            return found;
        }

        public static Track Read(string path)
        {
            var info = new FileInfo(path);
            var t = new Track { FilePath = path, Modified = info.LastWriteTimeUtc, Size = info.Length, Atmos = false };
            string ext = info.Extension.ToLowerInvariant();
            t.Codec = ext == ".ec3" || ext == ".eac3" ? "Dolby Digital Plus" : ext == ".ac3" ? "Dolby Digital"
                    : ext == ".ogg" ? "OGG" : ext == ".opus" ? "Opus" : ext.TrimStart('.').ToUpperInvariant();

#if !MAC
            ReadWindowsTags(t);
#endif
            try
            {
                using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (ext == ".m4a" || ext == ".mp4") Mp4(t, f);
                    else if (ext == ".flac") Flac(t, f);
                    else if (ext == ".wav") Wav(t, f);
                    else if (ext == ".ogg") Ogg(t, f);
                    else if (ext == ".ec3" || ext == ".eac3" || ext == ".ac3") Dolby(t, f);
                }
            }
            catch (Exception) { t.Unreadable = true; }
            if (t.Unreadable) t.Atmos = null;

            // Windows reports the unpacked rate for ALAC and FLAC, so work out the real one from the file size.
            if ((t.Kbps == 0 || t.Codec == "ALAC" || t.Codec == "FLAC") && t.Duration.TotalSeconds > 1) t.Kbps = (int)(t.Size * 8 / t.Duration.TotalSeconds / 1000);
            if (string.IsNullOrWhiteSpace(t.Title))
                t.Title = Regex.Replace(Path.GetFileNameWithoutExtension(path), @"^\d{1,3}[\s._-]+(?=\S)", "");
            if (string.IsNullOrWhiteSpace(t.Artist)) t.Artist = "Unknown artist";
            if (t.Album == null) t.Album = "";
            return t;
        }

#if !MAC
        // Windows already knows how to read tags for every format it supports.
        static void ReadWindowsTags(Track t)
        {
            try
            {
                var file = WinRt.Wait(Windows.Storage.StorageFile.GetFileFromPathAsync(t.FilePath)).Result;
                var p = WinRt.Wait(file.Properties.RetrievePropertiesAsync(new[] {
                    "System.Title", "System.Music.Artist", "System.Music.AlbumTitle", "System.Music.TrackNumber",
                    "System.Media.Duration", "System.Audio.EncodingBitrate", "System.Audio.SampleRate",
                    "System.Audio.ChannelCount", "System.Audio.SampleSize", "System.Audio.Format" })).Result;
                t.Title = Get(p, "System.Title") as string;
                object artist = Get(p, "System.Music.Artist");
                t.Artist = artist is string[] ? string.Join(", ", (string[])artist) : artist as string;
                t.Album = Get(p, "System.Music.AlbumTitle") as string;
                t.TrackNo = Int(p, "System.Music.TrackNumber");
                object d = Get(p, "System.Media.Duration");
                if (d != null) t.Duration = TimeSpan.FromTicks(Convert.ToInt64(d));
                t.Kbps = Int(p, "System.Audio.EncodingBitrate") / 1000;
                t.SampleRate = Int(p, "System.Audio.SampleRate");
                t.Channels = Int(p, "System.Audio.ChannelCount");
                string format = Get(p, "System.Audio.Format") as string;
                if (format != null && format.StartsWith("{00000163", StringComparison.Ordinal))
                {
                    t.Codec = "WMA Lossless"; t.Lossless = true; t.Bits = Int(p, "System.Audio.SampleSize");
                }
            }
            catch (Exception) { /* no tags: file name is used instead */ }
        }

        static object Get(IDictionary<string, object> p, string key) { object v; return p.TryGetValue(key, out v) ? v : null; }
        static int Int(IDictionary<string, object> p, string key) { object v = Get(p, key); return v == null ? 0 : (int)Convert.ToUInt32(v); }
#endif

        // ---- MP4 / M4A -------------------------------------------------------

        static void Mp4(Track t, FileStream f)
        {
            t.Unreadable = true;                  // until an audio track turns up
            var h = new byte[16];
            long pos = 0;
            while (pos + 8 <= f.Length)
            {
                f.Position = pos;
                int got = f.Read(h, 0, 16);
                long size = U32(h, 0);
                if (size == 1 && got == 16) size = ((long)U32(h, 8) << 32) | U32(h, 12);
                if (size == 0) size = f.Length - pos;
                if (size < 8) return;
                if (Name(h, 4) == "moov")
                {
                    if (size > 256 * 1024 * 1024 || pos + size > f.Length) return;
                    var b = new byte[size];
                    f.Position = pos;
                    int n = 0, r;
                    while (n < b.Length && (r = f.Read(b, n, b.Length - n)) > 0) n += r;
                    bool done = false;
                    foreach (var trak in Boxes(b, 8, b.Length, "trak"))
                        foreach (var mdia in Boxes(b, trak.Item1, trak.Item2, "mdia"))
                            foreach (var minf in Boxes(b, mdia.Item1, mdia.Item2, "minf"))
                                foreach (var stbl in Boxes(b, minf.Item1, minf.Item2, "stbl"))
                                    foreach (var stsd in Boxes(b, stbl.Item1, stbl.Item2, "stsd"))
                                        if (!done) done = SampleEntry(t, b, stsd.Item1 + 8, stsd.Item2);
                    t.Unreadable = !done;
                    return;
                }
                pos += size;
            }
        }

        // Returns false when the track isn't audio (e.g. a video or text track).
        static bool SampleEntry(Track t, byte[] b, int at, int end)
        {
            string type = Name(b, at + 4);
            int version = U16(b, at + 16);
            int kids = at + 36 + (version == 1 ? 16 : version == 2 ? 36 : 0);
            switch (type)
            {
                case "alac":
                    t.Codec = "ALAC"; t.Lossless = true;
                    foreach (var c in Boxes(b, kids, end, "alac"))
                    {
                        int k = c.Item1 + 4;
                        t.Bits = b[k + 5];
                        t.Channels = b[k + 9];
                        t.SampleRate = (int)U32(b, k + 20);
                    }
                    return true;
                case "fLaC":
                    t.Codec = "FLAC"; t.Lossless = true;
                    foreach (var c in Boxes(b, kids, end, "dfLa")) StreamInfo(t, b, c.Item1 + 8);
                    return true;
                case "ec-3":
                    t.Codec = "Dolby Digital Plus";
                    foreach (var c in Boxes(b, kids, end, "dec3")) Dec3(t, b, c.Item1, c.Item2);
                    return true;
                case "ac-3": t.Codec = "Dolby Digital"; return true;
                case "ac-4": t.Codec = "Dolby AC-4"; t.Atmos = null; return true;
                case "mp4a": t.Codec = "AAC"; return true;
                case "Opus": t.Codec = "Opus"; return true;
                case ".mp3": t.Codec = "MP3"; return true;
                default: return false;
            }
        }

        // Atmos on E-AC-3 is flagged by the "JOC" extension at the end of the dec3 box.
        static void Dec3(Track t, byte[] b, int at, int end)
        {
            var bits = new BitReader(b, at, end);
            int rate = bits.Read(13);
            if (rate > 0) t.Kbps = rate;
            int substreams = bits.Read(3) + 1;
            for (int i = 0; i < substreams; i++)
            {
                bits.Read(12);                    // fscod, bsid, reserved, asvc, bsmod
                int acmod = bits.Read(3), lfe = bits.Read(1);
                bits.Read(3);
                int dependents = bits.Read(4);
                bits.Read(dependents > 0 ? 9 : 1);
                if (i == 0) t.Channels = new[] { 2, 1, 2, 3, 3, 4, 4, 5 }[acmod] + lfe;
            }
            t.Atmos = bits.Left >= 16 && bits.Read(7) >= 0 && bits.Read(1) == 1;
        }

        static IEnumerable<Tuple<int, int>> Boxes(byte[] b, int at, int end, string name)
        {
            while (at + 8 <= end)
            {
                long size = U32(b, at);
                if (size == 0) size = end - at;
                if (size < 8 || at + size > end) yield break;
                if (Name(b, at + 4) == name) yield return Tuple.Create(at + 8, (int)(at + size));
                at += (int)size;
            }
        }

        // ---- FLAC / WAV ------------------------------------------------------

        static void Flac(Track t, FileStream f)
        {
            t.Codec = "FLAC"; t.Lossless = true;
            var h = new byte[10];
            f.Read(h, 0, 10);
            long start = Name(h, 0).StartsWith("ID3", StringComparison.Ordinal)
                ? 10 + ((h[6] << 21) | (h[7] << 14) | (h[8] << 7) | h[9]) : 0;
            var b = new byte[42];
            f.Position = start;
            if (f.Read(b, 0, 42) == 42 && Name(b, 0) == "fLaC") StreamInfo(t, b, 8);
        }

        static void StreamInfo(Track t, byte[] b, int at)
        {
            var bits = new BitReader(b, at + 10, at + 18);
            t.SampleRate = bits.Read(20);
            t.Channels = bits.Read(3) + 1;
            t.Bits = bits.Read(5) + 1;
        }

        static void Dolby(Track t, FileStream f)
        {
            DolbyFrames d = DolbyFrames.Read(f);
            t.Codec = d.Enhanced ? "Dolby Digital Plus" : "Dolby Digital";
            t.Atmos = d.Atmos;
            t.Duration = d.Duration;
            t.SampleRate = d.SampleRate;
            t.Channels = d.Channels;
            t.Kbps = d.Kbps;
        }

        // An .ogg can hold several formats; the first page names the one inside.
        static void Ogg(Track t, FileStream f)
        {
            var b = new byte[64];
            f.Read(b, 0, b.Length);
            string s = Encoding.ASCII.GetString(b);
            if (s.Contains("vorbis")) t.Codec = "Vorbis";
            else if (s.Contains("OpusHead")) t.Codec = "Opus";
            else if (s.Contains("FLAC")) { t.Codec = "FLAC"; t.Lossless = true; }
            else t.Unreadable = true;
        }

        static void Wav(Track t, FileStream f)
        {
            var r = new BinaryReader(f);
            f.Position = 12;
            while (f.Position + 8 <= f.Length)
            {
                string id = Encoding.ASCII.GetString(r.ReadBytes(4));
                long size = r.ReadUInt32();
                if (id != "fmt ") { f.Position += size + (size & 1); continue; }
                byte[] b = r.ReadBytes((int)Math.Min(size, 40));
                int tag = BitConverter.ToUInt16(b, 0);
                if (tag == 0xFFFE && b.Length >= 26) tag = BitConverter.ToUInt16(b, 24);
                t.Channels = BitConverter.ToUInt16(b, 2);
                t.SampleRate = BitConverter.ToInt32(b, 4);
                t.Kbps = BitConverter.ToInt32(b, 8) * 8 / 1000;
                t.Lossless = tag == 1 || tag == 3;      // PCM or float; anything else is compressed
                if (t.Lossless) t.Bits = BitConverter.ToUInt16(b, 14);
                return;
            }
        }

        static uint U32(byte[] b, int i) { return ((uint)b[i] << 24) | ((uint)b[i + 1] << 16) | ((uint)b[i + 2] << 8) | b[i + 3]; }
        static int U16(byte[] b, int i) { return (b[i] << 8) | b[i + 1]; }
        static string Name(byte[] b, int i) { return Encoding.ASCII.GetString(b, i, 4); }

        class BitReader
        {
            readonly byte[] b; int pos; readonly int end;
            public BitReader(byte[] data, int from, int to) { b = data; pos = from * 8; end = to * 8; }
            public int Left { get { return end - pos; } }
            public int Read(int n)
            {
                int v = 0;
                while (n-- > 0) { v = (v << 1) | (pos < end ? (b[pos >> 3] >> (7 - (pos & 7))) & 1 : 0); pos++; }
                return v;
            }
        }
    }

    public class LyricLine
    {
        public TimeSpan? Time;      // null when the file has no timestamps
        public string Text;
    }

    public static class Lyrics
    {
        static readonly Regex Stamp = new Regex(@"\G\s*\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]");
        static readonly Regex Tag = new Regex(@"^\s*\[([a-zA-Z#]+):(.*)\]\s*$");
        static readonly Regex WordStamp = new Regex(@"<\d+:\d{1,2}(?:[.:]\d{1,3})?>");

        // The .lrc with the same name, next to the song. Null when there isn't one (or it's empty).
        public static List<LyricLine> ForTrack(string audioPath)
        {
            string path = Path.ChangeExtension(audioPath, ".lrc");
            try { return File.Exists(path) ? Parse(ReadText(path)) : null; }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        static string ReadText(string path)
        {
            byte[] raw = File.ReadAllBytes(path);
            try
            {
                using (var r = new StreamReader(new MemoryStream(raw), new UTF8Encoding(false, true), true)) return r.ReadToEnd();
            }
            catch (DecoderFallbackException) { return Encoding.Default.GetString(raw); }
        }

        public static List<LyricLine> Parse(string text)
        {
            var timed = new List<LyricLine>();
            var plain = new List<LyricLine>();
            double offset = 0;
            foreach (string line in text.Replace("\r\n", "\n").Split('\n', '\r'))
            {
                var times = new List<TimeSpan>();
                int at = 0;
                for (Match m = Stamp.Match(line); m.Success; m = Stamp.Match(line, at))
                {
                    double s = int.Parse(m.Groups[1].Value) * 60 + int.Parse(m.Groups[2].Value);
                    if (m.Groups[3].Success) s += double.Parse("0." + m.Groups[3].Value, CultureInfo.InvariantCulture);
                    times.Add(TimeSpan.FromSeconds(s));
                    at = m.Index + m.Length;
                }
                if (times.Count > 0)
                {
                    string words = Regex.Replace(WordStamp.Replace(line.Substring(at), ""), @"\s+", " ").Trim();
                    timed.AddRange(times.Select(x => new LyricLine { Time = x, Text = words }));
                    continue;
                }
                Match tag = Tag.Match(line);
                if (tag.Success)
                {
                    if (tag.Groups[1].Value.ToLowerInvariant() == "offset")
                        double.TryParse(tag.Groups[2].Value.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out offset);
                }
                else plain.Add(new LyricLine { Text = line.Trim() });
            }
            if (timed.Any(l => l.Text.Length > 0))
            {
                // A positive offset means the lyrics should show up sooner.
                foreach (LyricLine l in timed)
                    l.Time = TimeSpan.FromMilliseconds(Math.Max(0, l.Time.Value.TotalMilliseconds - offset));
                return timed.OrderBy(l => l.Time.Value).ToList();
            }
            return plain.Any(l => l.Text.Length > 0) ? plain : null;
        }
    }

    // A playlist is a plain .m3u8 file, so other players can open it too.
    public class Playlist
    {
        public string FilePath;
        public List<string> Songs = new List<string>();
        public string Name { get { return Path.GetFileNameWithoutExtension(FilePath); } }

        public static List<Playlist> LoadAll(string folder)
        {
            var all = new List<Playlist>();
            if (!Directory.Exists(folder)) return all;
            foreach (string file in Directory.GetFiles(folder, "*.m3u8").OrderBy(f => f, StringComparer.CurrentCultureIgnoreCase))
            {
                try { all.Add(Load(file)); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            return all;
        }

        public static Playlist Load(string file)
        {
            var p = new Playlist { FilePath = file };
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string raw in File.ReadAllLines(file, Encoding.UTF8))
            {
                string line = raw.Trim();
                if (line.Length == 0 || line[0] == '#') continue;
                try { line = Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file), line)); }
                catch (Exception) { /* a web address or similar: keep as written */ }
                if (seen.Add(line)) p.Songs.Add(line);
            }
            return p;
        }

        public void Save()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath));
            string temp = FilePath + ".tmp";
            File.WriteAllLines(temp, new[] { "#EXTM3U" }.Concat(Songs), new UTF8Encoding(false));
            if (File.Exists(FilePath)) File.Replace(temp, FilePath, null);
            else File.Move(temp, FilePath);
        }
    }
}
