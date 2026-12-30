// Part of the decoder: listens to each Atmos object and guesses what it is, and measures the spectrum for the visualizer.
// Atmos files don't say which instrument an object is, so this goes by how it sounds: pitch, brightness and punch.
using System;

namespace SimplePlayer
{
    static class Fourier
    {
        public const int Size = 2048;
        static readonly float[] window = new float[Size], cos = new float[Size / 2], sin = new float[Size / 2];
        static readonly int[] order = new int[Size];
        static readonly float[] re = new float[Size], im = new float[Size];

        static Fourier()
        {
            for (int i = 0; i < Size; i++)
            {
                window[i] = 0.5f - 0.5f * (float)Math.Cos(2 * Math.PI * i / Size);
                for (int b = 0, v = i; b < 11; b++, v >>= 1) order[i] = order[i] << 1 | v & 1;
            }
            for (int i = 0; i < Size / 2; i++) { cos[i] = (float)Math.Cos(2 * Math.PI * i / Size); sin[i] = (float)-Math.Sin(2 * Math.PI * i / Size); }
        }

        // Power per frequency step (23.4 Hz each at 48 kHz) of the newest samples in a ring buffer.
        public static void Power(float[] ring, int start, float[] power)
        {
            for (int i = 0; i < Size; i++) { int j = order[i]; re[j] = ring[(start + i) & (Size - 1)] * window[i]; im[j] = 0; }
            for (int half = 1; half < Size; half *= 2)
                for (int step = Size / (half * 2), at = 0; at < Size; at += half * 2)
                    for (int k = 0; k < half; k++)
                    {
                        int a = at + k, b = a + half, w = k * step;
                        float x = re[b] * cos[w] - im[b] * sin[w], y = re[b] * sin[w] + im[b] * cos[w];
                        re[b] = re[a] - x; im[b] = im[a] - y; re[a] += x; im[a] += y;
                    }
            for (int i = 0; i < Size / 2; i++) power[i] = (re[i] * re[i] + im[i] * im[i]) / (Size * Size / 16f);
        }
    }

    class Spectrum
    {
        public const int Bars = 48;
        readonly float[] ring = new float[Fourier.Size], power = new float[Fourier.Size / 2];
        readonly double[] edge = new double[Bars + 1];
        int at;

        public Spectrum(int rate)
        {
            for (int i = 0; i <= Bars; i++) edge[i] = 40 * Math.Pow(16000 / 40.0, i / (double)Bars) * Fourier.Size / rate;
        }
        public void Hear(float v) { ring[at] = v; at = (at + 1) & (Fourier.Size - 1); }
        public void Write(byte[] b, int to)
        {
            Fourier.Power(ring, at, power);
            for (int i = 0; i < Bars; i++)
            {
                // Low bars are narrower than one frequency step, so read between steps there
                double most = 0, middle = (edge[i] + edge[i + 1]) / 2;
                if (edge[i + 1] - edge[i] < 1.5) { int k = (int)middle; double f = middle - k; most = power[k] * (1 - f) + power[k + 1] * f; }
                else for (int k = (int)edge[i]; k <= (int)edge[i + 1] && k < power.Length; k++) most = Math.Max(most, power[k]);
                double db = 10 * Math.Log10(most + 1e-12) + 14.0 * i / Bars;        // music gets quieter towards the top; even it out
                b[to + i] = (byte)(255 * Math.Max(0, Math.Min(1, (db + 58) / 46)));
            }
        }
    }

    enum Kind : byte { Music, Voice, Bass, Drums, Cymbals, Ambience }

    // What one object sounds like, averaged over about a second.
    class Ear
    {
        const int Small = Fourier.Size / 4;
        readonly float[] ring = new float[Fourier.Size], power = new float[Fourier.Size / 2], low = new float[Small];
        readonly int rate;
        int at;
        double all, deep, body, bright, harsh, tuned, tunedWeight, glide, glideWeight, punch, punchWeight, sway, swayWeight;
        double lastPitch, background, lastSample, calm;
        int candidate, streak;
        public Kind Kind { get; private set; }
        public double Level { get; private set; }                    // dB, right now

        // Shares of the sound by region. Highs are lifted first, the way ears do, or bass would win everywhere.
        public double Deep { get { return deep / all; } }            // under 170 Hz
        public double Bright { get { return bright / all; } }        // 2 to 5.5 kHz
        public double Harsh { get { return harsh / all; } }          // above that
        public double Tuned { get { return tuned / Math.Max(1e-12, tunedWeight); } }        // clear pitch, 0 to 1
        public double Glide { get { return glide / Math.Max(1e-12, glideWeight); } }        // pitch that slides, like a voice
        public double Punch { get { return punch / Math.Max(1e-12, punchWeight); } }        // sudden hits, dB
        public double Sway { get { return sway / Math.Max(1e-12, swayWeight); } }           // loudness moving at the pace of syllables, dB

        public Ear(int rate) { this.rate = rate; all = 1e-12; Level = -120; }

        public void Hear(float[] sound)
        {
            double keepStep = Math.Exp(-128.0 / rate), total = 0;
            for (int s = 0; s + 128 <= sound.Length; s += 128)
            {
                double e = 1e-10;
                for (int i = s; i < s + 128; i++) { float v = sound[i]; double x = v - lastSample; lastSample = v; e += x * x; total += v * v; }
                e /= 128;
                double jump = Math.Max(0, 10 * Math.Log10(e / (background + 1e-10)));
                background += (e - background) * 0.12;
                punch = punch * keepStep + e * jump; punchWeight = punchWeight * keepStep + e;
            }
            foreach (float v in sound) { ring[at] = v; at = (at + 1) & (Fourier.Size - 1); }
            Level = 10 * Math.Log10(total / Math.Max(1, sound.Length) + 1e-12);
            if (Level < -60) return;                                 // too quiet to judge: keep the last impression

            Fourier.Power(ring, at, power);
            double keep = Math.Exp(-(double)sound.Length / rate), a = 0, d = 0, b = 0, h = 0, m = 0;
            for (int i = 1; i < power.Length; i++)
            {
                double hz = (double)i * rate / Fourier.Size, p = power[i] * Math.Pow(hz / 1000, 1.2);
                a += p;
                if (hz < 170) d += p; else if (hz < 2000) m += p; else if (hz < 5500) b += p; else h += p;
            }
            all = all * keep + a + 1e-12; deep = deep * keep + d; body = body * keep + m; bright = bright * keep + b; harsh = harsh * keep + h;

            double mid = 10 * Math.Log10(m + 1e-9), w = Math.Sqrt(a);
            sway = sway * keep + w * Math.Min(12, Math.Abs(mid - calm)); swayWeight = swayWeight * keep + w;
            calm += (mid - calm) * 0.25;

            // Pitch: how well the sound repeats itself, and at what speed. Bass is taken out first so it can't mask a voice.
            double drift = 0;
            for (int i = 0; i < Small; i++)
            {
                double v = 0;
                for (int k = 0; k < 4; k++) v += ring[(at + i * 4 + k) & (Fourier.Size - 1)];
                drift += (v - drift) * 0.1;
                low[i] = (float)(v - drift);
            }
            int from = rate / 4 / 900, to = rate / 4 / 75, lag = 0;
            double best = 0, before = 1; bool falling = false;
            for (int l = from / 2; l <= to; l++)
            {
                double x = 0, e1 = 1e-9, e2 = 1e-9;
                for (int i = 0; i + l < Small; i++) { x += low[i] * low[i + l]; e1 += low[i] * low[i]; e2 += low[i + l] * low[i + l]; }
                double r = x / Math.Sqrt(e1 * e2);
                if (r < before) falling = true;                      // skip the slope away from zero
                before = r;
                if (falling && l >= from && r > best * 1.08) { best = r; lag = l; }
            }
            tuned = tuned * keep + best * w; tunedWeight = tunedWeight * keep + w;
            double pitch = best > 0.6 && lag > 0 ? 12 * Math.Log(rate / 4.0 / lag, 2) : 0;
            glide *= keep; glideWeight *= keep;
            if (pitch != 0 && lastPitch != 0)
            {
                double move = Math.Abs(pitch - lastPitch);
                if (move < 2.5) { glide += w * Math.Min(1, move); glideWeight += w; }
            }
            lastPitch = pitch;
        }

        // A new guess has to hold for a moment, so icons don't flicker.
        public void Settle(Kind now, int needed)
        {
            if ((int)now == candidate) streak++; else { candidate = (int)now; streak = 1; }
            if (streak >= needed) Kind = now;
        }
    }

    // Puts a name to every object. Atmos dots usually carry a blend, so each one is judged against the rest of the song.
    class Sorter
    {
        double usualPunch = 1.5;

        // front: how centred in front of you each object is (true = the spot where songs place the singer)
        public void Sort(Ear[] ears, bool[] front)
        {
            double loudest = -120, punch = 0; int heard = 0;
            foreach (Ear e in ears) { loudest = Math.Max(loudest, e.Level); if (e.Level > -45) { punch += e.Punch; heard++; } }
            if (heard > 0) usualPunch += (punch / heard - usualPunch) * 0.005;
            for (int i = 0; i < ears.Length; i++)
                if (ears[i].Level > -50) ears[i].Settle(Judge(ears[i], front[i], loudest), 12);
        }

        Kind Judge(Ear e, bool front, double loudest)
        {
            bool hits = e.Punch > Math.Max(2.0, usualPunch * 1.3);
            if (e.Deep > 0.45) return e.Punch > 9 ? Kind.Drums : Kind.Bass;
            if (front && e.Level > loudest - 16 && e.Harsh < 0.6 && !(hits && e.Tuned < 0.5)) return Kind.Voice;
            if (e.Harsh > 0.42 && e.Tuned < 0.62 && e.Punch > usualPunch) return Kind.Cymbals;
            if (hits && e.Tuned < 0.7) return Kind.Drums;
            if (e.Tuned > 0.8 && e.Glide > 0.28) return Kind.Voice;
            if (e.Tuned < 0.55 && e.Punch < usualPunch) return Kind.Ambience;      // no clear note and no hits: echo, air, crowd
            return Kind.Music;
        }
    }
}
