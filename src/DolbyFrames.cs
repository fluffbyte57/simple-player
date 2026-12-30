// Finds the Dolby (AC-3 / E-AC-3) frames in a file, whether it's a raw .ec3/.eac3/.ac3 or an .m4a/.mp4.
// Shared by the player and the decoder helper.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace SimplePlayer
{
    public class DolbyFrames
    {
        public readonly List<long> Offsets = new List<long>();
        public readonly List<int> Sizes = new List<int>();
        public int SampleRate, SamplesPerFrame = 1536, Channels, Kbps;
        public bool Enhanced;          // E-AC-3 rather than plain AC-3
        public bool Atmos;
        public TimeSpan Duration
        {
            get { return SampleRate == 0 ? TimeSpan.Zero : TimeSpan.FromSeconds((double)Offsets.Count * SamplesPerFrame / SampleRate); }
        }

        public static DolbyFrames Read(Stream f)
        {
            var d = new DolbyFrames();
            var start = new byte[8];
            f.Position = 0;
            f.Read(start, 0, 8);
            if (Encoding.ASCII.GetString(start, 4, 4) == "ftyp") d.ReadMp4(f); else d.ReadRaw(f);
            if (d.Offsets.Count == 0) throw new InvalidDataException("No Dolby audio found.");
            var first = new byte[Math.Min(d.Sizes[0], 256)];
            f.Position = d.Offsets[0];
            f.Read(first, 0, first.Length);
            d.ReadHeader(first);
            return d;
        }

        // ---- Raw stream ------------------------------------------------------

        static readonly int[] Rates = { 48000, 44100, 32000 };
        static readonly int[] Ac3Kbps = { 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576, 640 };

        // Size of the frame starting here, or 0 if this isn't one.
        static int FrameSize(byte[] h, out bool dependent)
        {
            dependent = false;
            if (h[0] != 0x0B || h[1] != 0x77) return 0;
            int bsid = h[5] >> 3;
            if (bsid > 10)
            {
                dependent = h[2] >> 6 == 1 || (h[2] >> 3 & 7) != 0;    // extra channels, belongs to the frame before it
                return (((h[2] & 7) << 8 | h[3]) + 1) * 2;
            }
            int rate = h[4] >> 6, code = h[4] & 63;
            if (rate == 3 || code >= 38) return 0;
            int kbps = Ac3Kbps[code / 2];
            return rate == 0 ? kbps * 4 : rate == 2 ? kbps * 6 : (kbps * 320 / 147 + (code & 1)) * 2;
        }

        void ReadRaw(Stream f)
        {
            var s = new BufferedStream(f, 1 << 16);
            var h = new byte[6];
            long pos = 0, skipped = 0;
            while (pos + 6 <= s.Length)
            {
                s.Position = pos;
                s.Read(h, 0, 6);
                bool dependent;
                int size = FrameSize(h, out dependent);
                if (size == 0)
                {
                    if (++skipped > 1 << 20) return;           // not a Dolby stream at all
                    pos++;
                    continue;
                }
                if (pos + size > s.Length) return;             // cut off at the end
                if (dependent && Offsets.Count > 0) Sizes[Sizes.Count - 1] = (int)(pos + size - Offsets[Offsets.Count - 1]);
                else { Offsets.Add(pos); Sizes.Add(size); }
                pos += size;
            }
        }

        // ---- Frame header: channels, rate, and the flag that marks Atmos -----

        void ReadHeader(byte[] h)
        {
            var b = new Bits(h);
            b.Read(16);
            if (h[5] >> 3 <= 10)
            {
                b.Read(16);
                SampleRate = Rates[Math.Min(b.Read(2), 2)];
                Kbps = Ac3Kbps[Math.Min(b.Read(6) / 2, 18)];
                b.Read(8);
                int mode = b.Read(3);
                if ((mode & 1) != 0 && mode != 1) b.Read(2);
                if ((mode & 4) != 0) b.Read(2);
                if (mode == 2) b.Read(2);
                Channels = ChannelCount(mode) + b.Read(1);
                return;
            }
            Enhanced = true;
            int type = b.Read(2); b.Read(3); b.Read(11);
            int fs = b.Read(2), blocks = 3;
            if (fs == 3) SampleRate = Rates[Math.Min(b.Read(2), 2)] / 2;
            else { SampleRate = Rates[fs]; blocks = b.Read(2); }
            SamplesPerFrame = new[] { 1, 2, 3, 6 }[blocks] * 256;
            int acmod = b.Read(3), lfe = b.Read(1);
            Channels = ChannelCount(acmod) + lfe;
            Kbps = (int)((long)Sizes[0] * 8 * SampleRate / SamplesPerFrame / 1000);

            b.Read(5); b.Read(5);
            for (int i = 0; i < (acmod == 0 ? 2 : 1); i++) { if (i == 1) b.Read(5); if (b.Read(1) == 1) b.Read(8); }
            if (type == 1 && b.Read(1) == 1) b.Read(16);
            if (b.Read(1) == 1)                                // mixing metadata
            {
                if (acmod > 2) b.Read(2);
                if ((acmod & 1) != 0 && acmod > 2) b.Read(6);
                if ((acmod & 4) != 0) b.Read(6);
                if (lfe == 1 && b.Read(1) == 1) b.Read(5);
                if (type == 0)
                {
                    if (b.Read(1) == 1) b.Read(6);
                    if (acmod == 0 && b.Read(1) == 1) b.Read(6);
                    if (b.Read(1) == 1) b.Read(6);
                    int mix = b.Read(2);
                    if (mix == 1) b.Read(5);
                    else if (mix == 2) b.Read(12);
                    else if (mix == 3) b.Skip((b.Read(5) + 2) * 8);
                    if (acmod < 2) for (int i = 0; i < (acmod == 0 ? 2 : 1); i++) if (b.Read(1) == 1) b.Read(14);
                    if (b.Read(1) == 1)
                    {
                        if (blocks == 0) b.Read(5);
                        else for (int i = 0; i < SamplesPerFrame / 256; i++) if (b.Read(1) == 1) b.Read(5);
                    }
                }
            }
            if (b.Read(1) == 1)                                // informational metadata
            {
                b.Read(5);
                if (acmod == 2) b.Read(4);
                if (acmod >= 6) b.Read(2);
                for (int i = 0; i < (acmod == 0 ? 2 : 1); i++) if (b.Read(1) == 1) b.Read(8);
                if (fs < 3) b.Read(1);
            }
            if (type == 0 && blocks != 3) b.Read(1);
            if (type == 2 && (blocks == 3 || b.Read(1) == 1)) b.Read(6);
            if (b.Read(1) == 1 && b.Read(6) >= 1) { b.Read(7); Atmos = b.Read(1) == 1; }
        }

        static int ChannelCount(int acmod) { return new[] { 2, 1, 2, 3, 3, 4, 4, 5 }[acmod]; }

        class Bits
        {
            readonly byte[] b; int pos;
            public Bits(byte[] data) { b = data; }
            public void Skip(int n) { pos += n; }
            public int Read(int n)
            {
                int v = 0;
                while (n-- > 0) { v = v << 1 | (pos >> 3 < b.Length ? b[pos >> 3] >> (7 - (pos & 7)) & 1 : 0); pos++; }
                return v;
            }
        }

        // ---- MP4 -------------------------------------------------------------

        void ReadMp4(Stream f)
        {
            var h = new byte[16];
            for (long pos = 0; pos + 8 <= f.Length; )
            {
                f.Position = pos;
                f.Read(h, 0, 16);
                long size = U32(h, 0);
                if (size == 1) size = (long)U32(h, 8) << 32 | U32(h, 12);
                if (size == 0) size = f.Length - pos;
                if (size < 8 || pos + size > f.Length) return;
                if (Encoding.ASCII.GetString(h, 4, 4) == "moov")
                {
                    var b = new byte[size];
                    f.Position = pos;
                    int n = 0, r;
                    while (n < b.Length && (r = f.Read(b, n, b.Length - n)) > 0) n += r;
                    Tracks(b, 8, b.Length);
                    return;
                }
                pos += size;
            }
        }

        void Tracks(byte[] b, int at, int end)
        {
            foreach (var trak in Boxes(b, at, end, "trak"))
                foreach (var mdia in Boxes(b, trak.Item1, trak.Item2, "mdia"))
                    foreach (var minf in Boxes(b, mdia.Item1, mdia.Item2, "minf"))
                        foreach (var stbl in Boxes(b, minf.Item1, minf.Item2, "stbl"))
                            foreach (var stsd in Boxes(b, stbl.Item1, stbl.Item2, "stsd"))
                            {
                                string type = Encoding.ASCII.GetString(b, stsd.Item1 + 12, 4);
                                if (Offsets.Count == 0 && (type == "ec-3" || type == "ac-3")) Table(b, stbl.Item1, stbl.Item2);
                            }
        }

        // Works out where each frame sits from the sample size, chunk and offset tables.
        void Table(byte[] b, int at, int end)
        {
            int stsz = 0, stsc = 0, stco = 0, co64 = 0;
            foreach (var x in Boxes(b, at, end, "stsz")) stsz = x.Item1;
            foreach (var x in Boxes(b, at, end, "stsc")) stsc = x.Item1;
            foreach (var x in Boxes(b, at, end, "stco")) stco = x.Item1;
            foreach (var x in Boxes(b, at, end, "co64")) co64 = x.Item1;
            if (stsz == 0 || stsc == 0 || stco + co64 == 0) return;
            int same = (int)U32(b, stsz + 4), count = (int)U32(b, stsz + 8);
            int runs = (int)U32(b, stsc + 4), run = 0, table = stco != 0 ? stco : co64, chunks = (int)U32(b, table + 4);
            for (int c = 0, s = 0; c < chunks; c++)
            {
                while (run + 1 < runs && U32(b, stsc + 8 + (run + 1) * 12) <= c + 1) run++;
                long pos = stco != 0 ? U32(b, stco + 8 + c * 4) : (long)U32(b, co64 + 8 + c * 8) << 32 | U32(b, co64 + 12 + c * 8);
                for (uint i = U32(b, stsc + 12 + run * 12); i > 0 && s < count; i--, s++)
                {
                    int size = same != 0 ? same : (int)U32(b, stsz + 12 + s * 4);
                    Offsets.Add(pos); Sizes.Add(size);
                    pos += size;
                }
            }
        }

        static IEnumerable<Tuple<int, int>> Boxes(byte[] b, int at, int end, string name)
        {
            while (at + 8 <= end)
            {
                long size = U32(b, at);
                if (size < 8 || at + size > end) yield break;
                if (Encoding.ASCII.GetString(b, at + 4, 4) == name) yield return Tuple.Create(at + 8, (int)(at + size));
                at += (int)size;
            }
        }

        static uint U32(byte[] b, int i) { return (uint)b[i] << 24 | (uint)b[i + 1] << 16 | (uint)b[i + 2] << 8 | b[i + 3]; }
    }
}
