using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Text.RegularExpressions;

namespace SunoForge;

public enum EncodeMode { Cbr320, Cbr256, Cbr192, Cbr128, Vbr0, Vbr2 }

public static class EncodeModes
{
    public static readonly (string Label, EncodeMode Mode)[] Options =
    {
        ("320 kbps (CBR)", EncodeMode.Cbr320), ("256 kbps (CBR)", EncodeMode.Cbr256),
        ("192 kbps (CBR)", EncodeMode.Cbr192), ("128 kbps (CBR)", EncodeMode.Cbr128),
        ("V0 — qualité max (VBR)", EncodeMode.Vbr0), ("V2 — standard (VBR)", EncodeMode.Vbr2),
    };

    public static EncodeMode Parse(string s) => s.ToLowerInvariant() switch
    {
        "256" => EncodeMode.Cbr256, "192" => EncodeMode.Cbr192, "128" => EncodeMode.Cbr128,
        "v0" => EncodeMode.Vbr0, "v2" => EncodeMode.Vbr2, _ => EncodeMode.Cbr320,
    };
}

public class ConversionException(string message) : Exception(message);

public static class Ffmpeg
{
    private static string? _path;

    public static string Locate()
    {
        if (_path != null) return _path;
        var exe = OperatingSystem.IsWindows() ? "ffmpeg.exe" : "ffmpeg";
        var nextToApp = Path.Combine(AppContext.BaseDirectory, exe);
        if (File.Exists(nextToApp)) { _path = nextToApp; return _path; }
        foreach (var dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
        {
            try
            {
                var candidate = Path.Combine(dir, exe);
                if (File.Exists(candidate)) { _path = candidate; return _path; }
            }
            catch { }
        }
        throw new ConversionException(
            "ffmpeg introuvable. " + (OperatingSystem.IsWindows()
                ? "Placez ffmpeg.exe à côté de SunoForge.exe."
                : "Installez-le : sudo apt install ffmpeg"));
    }

    public static double ProbeDuration(string file)
    {
        try
        {
            var output = RunCapture(FfmpegPath(), $"-hide_banner -i \"{file}\" 2>&1");
            var m = Regex.Match(output, "Duration:\\s*(\\d+):(\\d+):(\\d+(\\.\\d+)?)");
            if (m.Success)
                return int.Parse(m.Groups[1].Value) * 3600 + int.Parse(m.Groups[2].Value) * 60
                     + double.Parse(m.Groups[3].Value, CultureInfo.InvariantCulture);
        }
        catch { }
        return 0;
    }

    private static string FfmpegPath() => Locate();

    public static byte[] EncodeMp3(string input, EncodeMode mode, IProgress<double>? progress)
    {
        var tmp = Path.Combine(Path.GetTempPath(), $"sunoforge-{Guid.NewGuid():N}.mp3");
        try
        {
            string codec = mode switch
            {
                EncodeMode.Cbr320 => "-b:a 320k", EncodeMode.Cbr256 => "-b:a 256k",
                EncodeMode.Cbr192 => "-b:a 192k", EncodeMode.Cbr128 => "-b:a 128k",
                EncodeMode.Vbr0 => "-q:a 0", EncodeMode.Vbr2 => "-q:a 2", _ => "-b:a 320k",
            };
            var total = ProbeDuration(input);
            var args = $"-hide_banner -nostdin -loglevel error -progress pipe:1 -y -i \"{input}\" " +
                       $"-vn -map 0:a:0 -map_metadata -1 -map_chapters -1 -c:a libmp3lame {codec} -write_xing 1 -f mp3 \"{tmp}\"";
            RunStreaming(FfmpegPath(), args, line =>
            {
                if (total > 0 && line.StartsWith("out_time_us=") &&
                    long.TryParse(line["out_time_us=".Length..], out var us))
                    progress?.Report(Math.Min((double)us / 1_000_000 / total, 1.0));
            });
            if (!File.Exists(tmp) || new FileInfo(tmp).Length == 0)
                throw new ConversionException("ffmpeg n'a produit aucun audio");
            return File.ReadAllBytes(tmp);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }

    private static void RunStreaming(string exe, string args, Action<string> onLine)
    {
        var psi = new ProcessStartInfo(exe, args)
        {
            RedirectStandardOutput = true, RedirectStandardError = true,
            UseShellExecute = false, CreateNoWindow = true,
        };
        using var p = Process.Start(psi) ?? throw new ConversionException("impossible de lancer ffmpeg");
        string? errTail = null;
        var errTask = p.StandardError.ReadToEndAsync();
        string? line;
        while ((line = p.StandardOutput.ReadLine()) != null) onLine(line);
        p.WaitForExit();
        try { errTail = errTask.GetAwaiter().GetResult(); } catch { }
        if (p.ExitCode != 0)
            throw new ConversionException($"ffmpeg (code {p.ExitCode}) : {LastLines(errTail ?? "", 2)}");
    }

    private static string RunCapture(string exe, string args)
    {
        var psi = new ProcessStartInfo(exe, args)
        {
            RedirectStandardOutput = true, RedirectStandardError = true,
            UseShellExecute = false, CreateNoWindow = true,
        };
        using var p = Process.Start(psi)!;
        var output = p.StandardOutput.ReadToEnd();
        p.WaitForExit();
        return output;
    }

    private static string LastLines(string s, int n)
    {
        var lines = s.Split('\n').Where(l => !string.IsNullOrWhiteSpace(l)).TakeLast(n).ToArray();
        return string.Join(" | ", lines.Select(l => l.Trim()));
    }
}

public static class Cover
{
    private static readonly HttpClient Http = new(new HttpClientHandler
    {
        AllowAutoRedirect = true,
        AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate | DecompressionMethods.Brotli,
    })
    { Timeout = TimeSpan.FromSeconds(30) };

    public static (byte[] Data, string Mime)? Download(IEnumerable<string> urls)
    {
        foreach (var s in urls)
        {
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, s);
                req.Headers.UserAgent.ParseAdd("SunoForge/1.1");
                using var resp = Http.Send(req);
                if (!resp.IsSuccessStatusCode) continue;
                var data = resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult();
                if (data.Length <= 1024) continue;
                var mime = resp.Content.Headers.ContentType?.MediaType ?? "";
                if (!mime.StartsWith("image/"))
                {
                    if (data.Length > 2 && data[0] == 0xFF && data[1] == 0xD8) mime = "image/jpeg";
                    else if (data.Length > 4 && data[0] == 0x89 && data[1] == 0x50) mime = "image/png";
                    else continue;
                }
                else if (mime == "image/jpg") mime = "image/jpeg";
                return (data, mime);
            }
            catch { }
        }
        return null;
    }
}

public static class Converter
{
    public static string SanitizeFilename(string s)
    {
        var bad = Path.GetInvalidFileNameChars().Append(':').Append('/').Append('\\');
        var sb = new System.Text.StringBuilder();
        foreach (var c in s) sb.Append(bad.Contains(c) ? ' ' : c);
        var cleaned = sb.ToString().Trim();
        if (cleaned.Length == 0) cleaned = "piste";
        return cleaned.Length > 180 ? cleaned[..180] : cleaned;
    }

    public class Result
    {
        public string Output = "";
        public bool CoverOk;
        public bool MetaOk;
    }

    public static Result ConvertTrack(string audio, SunoMeta? meta, string outDir, EncodeMode mode,
                                      bool renameByTitle, IProgress<(double Fraction, string Phase)>? progress = null)
    {
        var m = meta != null
            ? meta
            : new SunoMeta();
        if (string.IsNullOrEmpty(m.Title)) m.Title = Path.GetFileNameWithoutExtension(audio);
        if (string.IsNullOrEmpty(m.Artist)) m.Artist = "El Gringo";

        void Report(double f, string phase) => progress?.Report((f, phase));

        Report(0.0, "pochette…");
        byte[]? cover = null;
        var coverMime = "image/jpeg";
        if (m.CoverUrls.Count > 0)
        {
            var c = Cover.Download(m.CoverUrls);
            if (c != null) { cover = c.Value.Data; coverMime = c.Value.Mime; }
        }

        byte[] audioData;
        var ext = Path.GetExtension(audio).TrimStart('.').ToLowerInvariant();
        if (ext == "mp3")
        {
            // déjà MP3 : recopie du flux, tags remplacés seulement
            audioData = Id3.StripExistingTags(File.ReadAllBytes(audio));
            Report(1.0, "tags");
        }
        else
        {
            Report(0.02, "encodage…");
            audioData = Ffmpeg.EncodeMp3(audio, mode,
                new Progress<double>(f => Report(0.05 + f * 0.9, "encodage…")));
        }

        Report(0.97, "écriture…");
        var tag = Id3.Build(m, cover, coverMime);
        var outAll = new byte[tag.Length + audioData.Length];
        Array.Copy(tag, 0, outAll, 0, tag.Length);
        Array.Copy(audioData, 0, outAll, tag.Length, audioData.Length);

        var baseName = renameByTitle
            ? SanitizeFilename($"{m.Artist} - {m.Title}")
            : SanitizeFilename(Path.GetFileNameWithoutExtension(audio));
        var dest = Path.Combine(outDir, baseName + ".mp3");
        int n = 2;
        while (File.Exists(dest)) dest = Path.Combine(outDir, $"{baseName} ({n++}).mp3");
        Directory.CreateDirectory(outDir);
        File.WriteAllBytes(dest, outAll);
        return new Result { Output = dest, CoverOk = cover != null, MetaOk = meta != null };
    }
}
