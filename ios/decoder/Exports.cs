// What the iPhone app can call. An iPhone app can't start a second program, so this runs inside it.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace SimplePlayer
{
    static unsafe class Exports
    {
        static readonly object oneAtATime = new object();      // Cavern keeps shared settings, so only one song is unpacked at once

        // The quality of one song, tab separated. Returns the length, or 0 if it can't be read.
        [UnmanagedCallersOnly(EntryPoint = "sp_info")]
        static int Info(byte* path, byte* result, int room)
        {
            try
            {
                string file = Marshal.PtrToStringUTF8((IntPtr)path);
                Track t = Library.Read(file);
                byte[] line = Encoding.UTF8.GetBytes(string.Join("\t", file, t.Codec, t.Lossless ? 1 : 0, t.Unreadable ? 1 : 0, t.SampleRate, t.Bits, t.Channels, t.Kbps,
                    t.Atmos == null ? "?" : t.Atmos.Value ? "1" : "0", (long)t.Duration.TotalMilliseconds));
                if (line.Length > room) return 0;
                Marshal.Copy(line, 0, (IntPtr)result, line.Length);
                return line.Length;
            }
            catch (Exception) { return 0; }
        }

        // Unpacks where every sound is, calling back once per frame until the song ends or the app says stop (0).
        [UnmanagedCallersOnly(EntryPoint = "sp_scenes")]
        static int Scenes(byte* path, long start, delegate* unmanaged<void*, byte*, int, int> each, void* context)
        {
            try
            {
                string file = Marshal.PtrToStringUTF8((IntPtr)path);
                lock (oneAtATime) Decoder.Run(file, false, start, new Hand(each, context));
                return 0;
            }
            catch (OperationCanceledException) { return 0; }
            catch (Exception) { return 1; }
        }

        // The decoder writes a description, then the sound, over and over. The iPhone plays the sound itself, so only the description is passed on.
        class Hand : Stream
        {
            readonly delegate* unmanaged<void*, byte*, int, int> each; readonly void* context; bool sound;
            public Hand(delegate* unmanaged<void*, byte*, int, int> e, void* c) { each = e; context = c; }
            public override void Write(byte[] b, int offset, int count)
            {
                sound = !sound;
                if (!sound) return;
                fixed (byte* p = &b[offset]) if (each(context, p, count) == 0) throw new OperationCanceledException();
            }
            public override void Flush() { }
            public override bool CanRead { get { return false; } }
            public override bool CanSeek { get { return false; } }
            public override bool CanWrite { get { return true; } }
            public override long Length { get { throw new NotSupportedException(); } }
            public override long Position { get { throw new NotSupportedException(); } set { throw new NotSupportedException(); } }
            public override int Read(byte[] b, int o, int c) { throw new NotSupportedException(); }
            public override long Seek(long o, SeekOrigin w) { throw new NotSupportedException(); }
            public override void SetLength(long v) { throw new NotSupportedException(); }
        }
    }
}
