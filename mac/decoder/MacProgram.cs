// What the Mac app asks for:
//   decoder info <text file with one song path per line>     quality of each song, tab separated
//   decoder <song> speakers <start in samples>               see Decoder.cs
using System;
using System.IO;
using System.Text;

namespace SimplePlayer
{
    static class MacProgram
    {
        static int Main(string[] args)
        {
            if (args.Length != 2 || args[0] != "info") return Decoder.Main(args);
            using (var output = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)))
                foreach (string path in File.ReadAllLines(args[1]))
                {
                    try
                    {
                        Track t = Library.Read(path);
                        output.Write(string.Join("\t", path, t.Codec, t.Lossless ? 1 : 0, t.Unreadable ? 1 : 0, t.SampleRate, t.Bits, t.Channels, t.Kbps,
                            t.Atmos == null ? "?" : t.Atmos.Value ? "1" : "0", (long)t.Duration.TotalMilliseconds) + "\n");
                    }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
            return 0;
        }
    }
}
