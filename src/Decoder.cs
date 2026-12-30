// The Dolby decoder helper. Runs next to the player and writes its output in pieces, each made of:
//   4 bytes  length of the sound      1 byte  number of objects
//   5 bytes per object: x, y, z (-127 to 127), loudness (0 to 255) and what it sounds like (see Kind)
//   48 bytes: the spectrum, low to high (0 to 255)
//   the sound itself, 24-bit stereo
// Usage: decoder <file> <headphones|speakers> <start in samples>
//
// Uses Cavern (https://github.com/VoidXH/Cavern, by https://en.sbence.hu) to unpack the Atmos objects and
// place each one in 3D space. For headphones they go through a head model, so sound comes from around and above you.
using System;
using System.Collections.Generic;
using System.IO;
using Cavern;
using Cavern.Format;
using Cavern.Format.Renderers;

namespace SimplePlayer
{
    static class Decoder
    {
        const int Lead = 32;            // frames decoded and thrown away before the start, so a jump begins cleanly

        const float SubGain = 1.4f;     // the subwoofer channel, next to the others
        const float HeadGain = 2.1f;    // how much louder the head model makes everything else

        internal static int Main(string[] args)
        {
            try { Run(args[0], args[1] == "headphones", long.Parse(args[2])); return 0; }
            catch (IOException e) { Console.Error.WriteLine(e.Message); return 2; }      // also: the player closed the pipe
            catch (Exception e) { Console.Error.WriteLine(e.GetType().Name + ": " + e.Message); return 1; }
        }

        static void Run(string path, bool headphones, long start)
        {
            using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (Stream output = Console.OpenStandardOutput())
            {
                DolbyFrames frames = DolbyFrames.Read(file);
                int size = frames.SamplesPerFrame, first = (int)Math.Min(start / size, frames.Offsets.Count);
                int from = Math.Max(0, first - Lead);

                headphones &= frames.SampleRate == 48000;       // the head model only exists at 48 kHz
                Listener.HeadphoneVirtualizer = headphones;
                if (!headphones) Listener.ReplaceChannels(2);
                var listener = new Listener(false) { SampleRate = frames.SampleRate, UpdateRate = size, Normalizer = 0 };

                AudioReader reader = AudioReader.Open(new FrameStream(file, frames, from));
                reader.ReadHeader();
                var objects = reader.GetRenderer().Objects;
                listener.AttachSources(objects);

                // Everything but the subwoofer has a place in the room. Which one that is only shows after the first frame.
                List<Source> placed = null; Source sub = null;
                byte[] head = null; Ear[] ears = null; bool[] front = null;
                var sorter = new Sorter();

                // Unpacking Atmos objects delays them by about 10 ms, but not the subwoofer channel. Hold it back to match,
                // or the two pull against each other and bass goes missing. (Measured across a library of songs.)
                var late = new float[1 + (frames.Atmos ? 480 : 0) + (headphones ? 210 : 0)]; int lateAt = 0;       // the head model adds its own delay

                // Cavern's head model is about 12 dB short of bass. Without this the sound comes out thin.
                var spectrum = new Spectrum(frames.SampleRate);
                Shelf bassLeft = null, bassRight = null;
                if (headphones) { bassLeft = new Shelf(125, 12.5, frames.SampleRate); bassRight = new Shelf(125, 12.5, frames.SampleRate); }

                // Level both modes to about where normal music sits. The limiter only touches the odd peak.
                var limiter = new Limiter(headphones ? 0.6f : 1.5f, frames.SampleRate);
                long drop = (long)(first - from) * size + start % size + limiter.Delay;
                long left = (long)frames.Offsets.Count * size - start;
                var bytes = new byte[size * 6];
                for (int i = from; left > 0; i++)
                {
                    float[] block = i < frames.Offsets.Count ? listener.Render() : new float[size * 2];
                    int step = block.Length / size, n = 0;     // left and right are the first two of several channels
                    if (placed == null)
                    {
                        placed = new List<Source>();
                        foreach (Source o in objects) if (o.LFE) sub = o; else placed.Add(o);
                        head = new byte[5 + placed.Count * 5 + Spectrum.Bars];
                        front = new bool[placed.Count];
                        ears = new Ear[placed.Count];
                        for (int o = 0; o < ears.Length; o++) ears[o] = new Ear(frames.SampleRate);
                    }
                    // Cavern throws the subwoofer channel away when there's no subwoofer to send it to, so it's mixed in here.
                    float[] boom = sub == null || i >= frames.Offsets.Count ? null : Sound(sub);
                    float boomGain = sub == null ? 0 : sub.Volume * SubGain * (headphones ? HeadGain : 1);
                    for (int s = 0; s < block.Length; s += step)
                    {
                        float l = block[s], r = block[s + 1];
                        if (headphones) { l = bassLeft.Process(l); r = bassRight.Process(r); }
                        float v = late[lateAt];
                        late[lateAt] = boom != null && s / step < boom.Length ? boom[s / step] * boomGain : 0;
                        lateAt = (lateAt + 1) % late.Length;
                        l += v; r += v;
                        limiter.Process(ref l, ref r);
                        spectrum.Hear((l + r) / 2);
                        if (drop > 0) { drop--; continue; }
                        if (left-- <= 0) break;
                        Put(bytes, ref n, l); Put(bytes, ref n, r);
                    }
                    for (int o = 0; o < ears.Length; o++) { float[] sound = Sound(placed[o]); if (sound != null) ears[o].Hear(sound); front[o] = InFront(placed[o]); }
                    sorter.Sort(ears, front);
                    if (n == 0) continue;
                    BitConverter.GetBytes(n).CopyTo(head, 0);
                    head[4] = (byte)placed.Count;
                    for (int o = 0; o < placed.Count; o++) { Describe(placed[o], head, 5 + o * 5); head[9 + o * 5] = (byte)ears[o].Kind; }
                    spectrum.Write(head, head.Length - Spectrum.Bars);
                    output.Write(head, 0, head.Length);
                    output.Write(bytes, 0, n);
                }
                output.Flush();
            }
        }

        static void Describe(Source s, byte[] b, int at)
        {
            var p = s.Position / Listener.EnvironmentSize;
            b[at] = Place(p.X); b[at + 1] = Place(p.Y); b[at + 2] = Place(p.Z);
            double power = 0;
            float[] sound = Sound(s);
            if (sound != null) { foreach (float v in sound) power += v * v; power /= sound.Length; }
            double db = 10 * Math.Log10(power + 1e-12);        // -54 dB and below is silence, -9 dB is full size
            b[at + 3] = (byte)(255 * Math.Max(0, Math.Min(1, (db + 54) / 45)));
        }
        static bool InFront(Source s)
        {
            var p = s.Position / Listener.EnvironmentSize;
            return Math.Abs(p.X) < 0.15f && p.Z > 0.7f && p.Y < 0.3f;
        }
        static float[] Sound(Source s)
        {
            float[] sound = s.Rendered == null || s.Rendered.Channels == 0 ? null : s.Rendered[0];
            return sound == null || sound.Length == 0 ? null : sound;
        }
        static byte Place(float v) { return (byte)(sbyte)Math.Round(127 * Math.Max(-1f, Math.Min(1f, v))); }

        static void Put(byte[] b, ref int n, float v)
        {
            int i = (int)(Math.Max(-1f, Math.Min(1f, v)) * 8388607f);
            b[n++] = (byte)i; b[n++] = (byte)(i >> 8); b[n++] = (byte)(i >> 16);
        }
    }

    // Lifts everything below a frequency (the standard "low shelf" filter).
    class Shelf
    {
        readonly double b0, b1, b2, a1, a2; double x1, x2, y1, y2;
        public Shelf(double hz, double db, int rate)
        {
            double a = Math.Pow(10, db / 40), w = 2 * Math.PI * hz / rate, c = Math.Cos(w);
            double k = Math.Sin(w) / Math.Sqrt(2) * 2 * Math.Sqrt(a), a0 = a + 1 + (a - 1) * c + k;
            b0 = a * (a + 1 - (a - 1) * c + k) / a0;
            b1 = 2 * a * (a - 1 - (a + 1) * c) / a0;
            b2 = a * (a + 1 - (a - 1) * c - k) / a0;
            a1 = -2 * (a - 1 + (a + 1) * c) / a0;
            a2 = (a + 1 + (a - 1) * c - k) / a0;
        }
        public float Process(float v)
        {
            double y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
            x2 = x1; x1 = v; y2 = y1; y1 = y;
            return (float)y;
        }
    }

    // Looks 5 ms ahead and eases the level down before a peak, instead of clipping it.
    class Limiter
    {
        const float Ceiling = 0.97f;
        public readonly int Delay;
        readonly float gain, release;
        readonly float[] left, right, need, eased;
        int at; float held = 1; double sum;

        public Limiter(float gain, int rate)
        {
            this.gain = gain;
            int n = rate / 200;
            Delay = n * 2;
            release = 1 - (float)Math.Exp(-1.0 / (rate * 0.15));
            left = new float[n * 2]; right = new float[n * 2]; need = new float[n]; eased = new float[n];
            for (int i = 0; i < n; i++) { need[i] = 1; eased[i] = 1; }
            sum = n;
            minimum = 1;
        }

        float minimum; int minimumAge;

        public void Process(ref float l, ref float r)
        {
            int n = need.Length, slot = at % n, d = at % left.Length;
            float a = l * gain, b = r * gain;
            float peak = Math.Max(Math.Abs(a), Math.Abs(b));
            need[slot] = peak > Ceiling ? Ceiling / peak : 1;
            // Lowest gain needed over the last n samples.
            if (need[slot] <= minimum) { minimum = need[slot]; minimumAge = 0; }
            else if (++minimumAge >= n)
            {
                minimum = 1;
                for (int i = 1; i <= n; i++) { float v = need[(slot + i) % n]; if (v <= minimum) { minimum = v; minimumAge = n - i; } }
            }
            held = Math.Min(minimum, held + (1 - held) * release);
            sum += held - eased[slot];
            eased[slot] = held;
            float g = (float)(sum / n);
            l = left[d] * g; r = right[d] * g;
            left[d] = a; right[d] = b;
            at = (at + 1) % left.Length;
        }
    }

    // The Dolby frames of a file as one continuous stream, starting from a chosen frame.
    class FrameStream : Stream
    {
        readonly Stream file; readonly DolbyFrames frames; int frame, inside;
        public FrameStream(Stream f, DolbyFrames d, int from) { file = f; frames = d; frame = from; }
        public override int Read(byte[] buffer, int offset, int count)
        {
            int done = 0;
            while (done < count && frame < frames.Offsets.Count)
            {
                file.Position = frames.Offsets[frame] + inside;
                int n = file.Read(buffer, offset + done, Math.Min(count - done, frames.Sizes[frame] - inside));
                if (n <= 0) break;
                done += n; inside += n;
                if (inside == frames.Sizes[frame]) { frame++; inside = 0; }
            }
            position += done;
            return done;
        }
        long position;
        public override bool CanRead { get { return true; } }
        public override bool CanSeek { get { return false; } }
        public override bool CanWrite { get { return false; } }
        public override long Length { get { long n = 0; foreach (int s in frames.Sizes) n += s; return n; } }
        public override long Position { get { return position; } set { throw new NotSupportedException(); } }
        public override long Seek(long o, SeekOrigin w) { throw new NotSupportedException(); }
        public override void SetLength(long v) { throw new NotSupportedException(); }
        public override void Write(byte[] b, int o, int c) { throw new NotSupportedException(); }
        public override void Flush() { }
    }
}
