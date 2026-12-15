using System.Runtime.InteropServices;

namespace SunoForge;

public static class Cli
{
    public static int Run(string[] args)
    {
        if (OperatingSystem.IsWindows()) AttachConsole(-1); // ATTACH_PARENT_PROCESS

        string? Val(string key)
        {
            int i = Array.IndexOf(args, key);
            return i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
        }

        var audioPath = Val("--audio");
        var outDir = Val("--out");
        if (audioPath == null || outDir == null)
        {
            Console.Error.WriteLine("usage: SunoForge --cli --audio F[,F…] [--meta F[,F…]]… --out DIR [--bitrate 320|256|192|128|v0|v2] [--name title|source]");
            return 2;
        }
        var metaFiles = new List<string>();
        for (int i = 0; i < args.Length - 1; i++)
            if (args[i] == "--meta")
                metaFiles.AddRange(args[i + 1].Split(','));
        var audios = audioPath.Split(',');
        var mode = EncodeModes.Parse(Val("--bitrate") ?? "320");
        bool rename = Val("--name") != "source";
        Directory.CreateDirectory(outDir);
        int code = 0;
        foreach (var (audio, meta) in Matcher.PairTracks(audios, metaFiles))
        {
            try
            {
                var res = Converter.ConvertTrack(audio, meta, outDir, mode, rename);
                Console.WriteLine($"OK {res.Output} cover={res.CoverOk} meta={res.MetaOk}");
            }
            catch (Exception e)
            {
                Console.WriteLine($"ERR {audio} {e.Message}");
                code = 1;
            }
        }
        return code;
    }

    [DllImport("kernel32.dll")] private static extern bool AttachConsole(int dwProcessId);
}
