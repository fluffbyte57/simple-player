// Plays Dolby songs: runs the decoder helper and hands its sound to the Windows media player.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using Windows.Media.Core;
using Windows.Media.MediaProperties;
using Windows.Storage.Streams;

namespace SimplePlayer
{
    public class DolbySource : IDisposable
    {
        const int Bars = 48;                        // visualizer bars per frame, after the objects
        const int FrameBytes = 6;                   // 24-bit stereo

        public readonly MediaStreamSource Media;
        public volatile bool Headphones;            // takes effect on the next seek

        readonly string file;
        readonly int rate, frame;
        readonly byte[][] scenes;                   // where every sound is, per frame of the song
        readonly long total;
        readonly object gate = new object();
        Process decoder;
        long position;                              // next sample to hand over
        int failures;                               // decoder stops in a row without any sound in between
        bool closed;

        public DolbySource(string path, bool headphones)
        {
            file = path;
            Headphones = headphones;
            if (!File.Exists(DotNet)) throw new InvalidOperationException("Dolby songs need Microsoft's free .NET 10 runtime installed.");
            DolbyFrames info;
            using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) info = DolbyFrames.Read(f);
            rate = info.SampleRate;
            frame = info.SamplesPerFrame;
            total = (long)info.Offsets.Count * frame;
            scenes = new byte[info.Offsets.Count + 1][];

            Media = new MediaStreamSource(new AudioStreamDescriptor(AudioEncodingProperties.CreatePcm((uint)rate, 2, 24)));
            Media.CanSeek = true;
            Media.Duration = info.Duration;
            Media.BufferTime = TimeSpan.FromMilliseconds(300);
            Media.Starting += (s, e) =>
            {
                lock (gate)
                {
                    TimeSpan? to = e.Request.StartPosition;
                    if (to == null) return;         // resuming from pause
                    position = Math.Max(0, Math.Min(total, (long)(to.Value.TotalSeconds * rate)));
                    failures = 0;
                    Start();
                    e.Request.SetActualStartPosition(TimeSpan.FromSeconds((double)position / rate));
                }
            };
            Media.SampleRequested += (s, e) =>
            {
                lock (gate)
                {
                    byte[] data = Next();
                    if (data == null)
                    {
                        if (!closed && position < total) s.NotifyError(MediaStreamSourceErrorStatus.DecodeError);
                        return;                     // no sample means the song is over
                    }
                    var w = new DataWriter();
                    w.WriteBytes(data);
                    var sample = MediaStreamSample.CreateFromBuffer(w.DetachBuffer(), TimeSpan.FromSeconds((double)position / rate));
                    int count = data.Length / FrameBytes;
                    sample.Duration = TimeSpan.FromSeconds((double)count / rate);
                    e.Request.Sample = sample;
                    position += count;
                }
            };
        }

        byte[] Next()
        {
            while (!closed && position < total)
            {
                if (decoder == null) Start();
                byte[] head = Take(5), scene = head == null ? null : Take(head[4] * 5 + Bars);
                byte[] sound = scene == null ? null : Take(BitConverter.ToInt32(head, 0));
                if (sound != null)
                {
                    failures = 0;
                    scenes[(position + sound.Length / FrameBytes / 2) / frame] = scene;
                    return sound;
                }
                Stop();                             // the decoder stopped early: pick up again from the exact same spot
                if (++failures >= 3) return null;
            }
            return null;
        }

        // Exactly this many bytes from the decoder, or null if it stopped.
        byte[] Take(int count)
        {
            var b = new byte[count];
            int n = 0, r;
            try { while (n < count && (r = decoder.StandardOutput.BaseStream.Read(b, n, count - n)) > 0) n += r; }
            catch (IOException) { }
            return n == count ? b : null;
        }

        // Where the sounds are at this moment of the song. Null if that part hasn't been decoded.
        public SoundSpot[] SceneAt(TimeSpan time)
        {
            byte[] a, b; float f;
            if (!Around(time, out a, out b, out f)) return null;
            var spots = new SoundSpot[(a.Length - Bars) / 5];
            for (int o = 0; o < spots.Length; o++)
            {
                int k = o * 5;
                spots[o].Kind = a[k + 4];
                spots[o].X = Blend(a[k], b[k], f); spots[o].Y = Blend(a[k + 1], b[k + 1], f); spots[o].Z = Blend(a[k + 2], b[k + 2], f);
                spots[o].Level = (a[k + 3] + (b[k + 3] - a[k + 3]) * f) / 255;
            }
            return spots;
        }

        // The spectrum at this moment, low to high, 0 to 1.
        public float[] SpectrumAt(TimeSpan time)
        {
            byte[] a, b; float f;
            if (!Around(time, out a, out b, out f)) return null;
            var bars = new float[Bars];
            for (int i = 0; i < Bars; i++) { int k = a.Length - Bars + i; bars[i] = (a[k] + (b[k] - a[k]) * f) / 255; }
            return bars;
        }

        // The two frames either side of a moment, and how far between them it is.
        bool Around(TimeSpan time, out byte[] a, out byte[] b, out float f)
        {
            double at = Math.Max(0, time.TotalSeconds * rate / frame - 0.5);
            int i = (int)at;
            f = (float)(at - i);
            a = i < scenes.Length ? scenes[i] : null;
            b = i + 1 < scenes.Length && scenes[i + 1] != null ? scenes[i + 1] : a;
            return a != null;
        }
        static float Blend(byte a, byte b, float f) { return ((sbyte)a + ((sbyte)b - (sbyte)a) * f) / 127; }

        void Start()
        {
            Stop();
            if (closed) return;
            decoder = Process.Start(new ProcessStartInfo(DotNet, string.Format("exec \"{0}\" \"{1}\" {2} {3}",
                Path.Combine(Unpack(), "decoder.dll"), file, Headphones ? "headphones" : "speakers", position))
            { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true });
        }

        void Stop()
        {
            if (decoder == null) return;
            try { decoder.Kill(); }
            catch (InvalidOperationException) { }              // already finished
            catch (System.ComponentModel.Win32Exception) { }   // finishing right now
            decoder.Dispose();
            decoder = null;
        }

        public void Dispose()
        {
            closed = true;
            Process p = decoder;                                // unblocks a read that's under way
            try { if (p != null) p.Kill(); } catch (Exception) { }
            lock (gate) Stop();
        }

        static string DotNet
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "dotnet", "dotnet.exe"); }
        }

        // The decoder travels inside the .exe and is unpacked the first time it's needed.
        static string unpacked;
        static string Unpack()
        {
            if (unpacked != null) return unpacked;
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SimplePlayer", "decoder-" + Version());
            Directory.CreateDirectory(dir);
            Assembly me = Assembly.GetExecutingAssembly();
            foreach (string name in new[] { "Cavern.dll", "Cavern.Format.dll", "decoder.dll", "decoder.runtimeconfig.json" })
                using (Stream s = me.GetManifestResourceStream(name))
                {
                    var b = new byte[s.Length];
                    s.Read(b, 0, b.Length);
                    string target = Path.Combine(dir, name);
                    if (!File.Exists(target) || !Same(File.ReadAllBytes(target), b)) File.WriteAllBytes(target, b);
                }
            return unpacked = dir;
        }

        // Every build gets its own folder, so an older player that's still open never picks up a newer decoder.
        static string Version()
        {
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("decoder.dll"))
            using (var hash = System.Security.Cryptography.SHA256.Create())
                return BitConverter.ToString(hash.ComputeHash(s), 0, 6).Replace("-", "").ToLowerInvariant();
        }

        static bool Same(byte[] a, byte[] b)
        {
            if (a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
            return true;
        }

        // Is Windows currently playing through headphones or a headset?
        public static bool OnHeadphones()
        {
            try
            {
                string id = Windows.Media.Devices.MediaDevice.GetDefaultAudioRenderId(Windows.Media.Devices.AudioDeviceRole.Default);
                Match m = Regex.Match(id, @"\{0\.0\.0\.0+\}\.(\{[0-9a-fA-F-]+\})");
                using (RegistryKey k = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render\" + m.Groups[1].Value + @"\Properties"))
                {
                    object kind = k.GetValue("{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},0");
                    if (kind is int && ((int)kind == 3 || (int)kind == 5)) return true;      // headphones, headset
                    string name = k.GetValue("{a45c254e-df1c-4efd-8020-67d146a850e0},2") + " " + k.GetValue("{b3f8fa53-0004-438e-9003-51a46e139bfc},6");
                    return Regex.IsMatch(name, "headphone|headset|airpods|earphone|earbud|buds", RegexOptions.IgnoreCase);
                }
            }
            catch (Exception) { return false; }
        }
    }
}
