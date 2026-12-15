using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace SunoForge;

public class SunoMeta
{
    public string Title = "";
    public string Artist = "";
    public string Album = "";
    public string Genre = "";
    public string Year = "";
    public string TrackNo = "";
    public string Lyrics = "";
    public List<string> CoverUrls = new();
    public string SunoId = "";
    public string Style = "";
    public string SourceName = "";

    public static string CleanSunoText(string s) => s.Replace("\\[", "[").Replace("\\]", "]");

    // Extrait l'objet JSON équilibré à partir de la première accolade
    public static string? ExtractJsonObject(string s)
    {
        int start = s.IndexOf('{');
        if (start < 0) return null;
        int depth = 0; bool inStr = false, esc = false;
        for (int i = start; i < s.Length; i++)
        {
            char c = s[i];
            if (esc) { esc = false; }
            else if (c == '\\' && inStr) { esc = true; }
            else if (c == '"') { inStr = !inStr; }
            else if (!inStr)
            {
                if (c == '{') depth++;
                else if (c == '}')
                {
                    depth--;
                    if (depth == 0) return s.Substring(start, i - start + 1);
                }
            }
        }
        return null;
    }

    public static SunoMeta? Parse(string path)
    {
        string raw;
        try { raw = File.ReadAllText(path); } catch { return null; }
        var m = new SunoMeta { SourceName = Path.GetFileName(path) };

        var jsonText = ExtractJsonObject(raw);
        if (jsonText != null)
        {
            try
            {
                using var doc = JsonDocument.Parse(jsonText);
                var o = doc.RootElement;
                m.Title = GetStr(o, "title");
                m.Artist = NonEmpty(GetStr(o, "display_name"), GetStr(o, "handle"));
                m.SunoId = GetStr(o, "id");
                var created = GetStr(o, "created_at");
                if (created.Length >= 4) m.Year = created[..4];
                if (o.TryGetProperty("batch_index", out var bi) && bi.ValueKind == JsonValueKind.Number)
                    m.TrackNo = bi.GetInt32().ToString();
                if (o.TryGetProperty("metadata", out var md) && md.ValueKind == JsonValueKind.Object)
                {
                    m.Style = GetStr(md, "tags");
                    m.Lyrics = CleanSunoText(GetStr(md, "prompt"));
                }
                var dt = GetStr(o, "display_tags");
                m.Genre = NonEmpty(dt, m.Style.Length > 200 ? m.Style[..200] : m.Style);
                if (o.TryGetProperty("albums", out var albums) && albums.ValueKind == JsonValueKind.Array
                    && albums.GetArrayLength() > 0)
                    m.Album = GetStr(albums[0], "name");
                foreach (var key in new[] { "image_large_url", "image_url" })
                {
                    var u = GetStr(o, key);
                    if (!string.IsNullOrEmpty(u)) m.CoverUrls.Add(u);
                }
            }
            catch { /* JSON invalide : on retombe sur les sections texte */ }
        }

        if (string.IsNullOrEmpty(m.Title)) m.Title = SectionValue(raw, "--- Track Information ---", "Title") ?? "";
        if (string.IsNullOrEmpty(m.Artist)) m.Artist = SectionValue(raw, "--- Track Information ---", "Artist") ?? "";
        if (string.IsNullOrEmpty(m.SunoId)) m.SunoId = SectionValue(raw, "--- Creation Details ---", "Track ID") ?? "";
        if (m.CoverUrls.Count == 0)
        {
            int idx = raw.IndexOf("Cover Art URL:", StringComparison.Ordinal);
            if (idx >= 0)
            {
                var rest = raw[(idx + "Cover Art URL:".Length)..].Trim();
                var line = rest.Split('\n')[0].Trim();
                if (line.StartsWith("http")) m.CoverUrls.Add(line);
            }
        }
        if (string.IsNullOrEmpty(m.Lyrics))
        {
            int li = raw.IndexOf("--- Lyrics ---", StringComparison.Ordinal);
            if (li >= 0)
            {
                var after = raw[(li + "--- Lyrics ---".Length)..];
                int end = after.IndexOf("Cover Art URL:", StringComparison.Ordinal);
                m.Lyrics = CleanSunoText((end >= 0 ? after[..end] : after).Trim());
            }
        }
        if (string.IsNullOrEmpty(m.Title) && string.IsNullOrEmpty(m.SunoId)) return null;
        return m;
    }

    private static string GetStr(JsonElement e, string key) =>
        e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? (v.GetString() ?? "") : "";

    private static string NonEmpty(params string[] xs)
    {
        foreach (var x in xs) if (!string.IsNullOrEmpty(x)) return x;
        return "";
    }

    private static string? SectionValue(string raw, string header, string key)
    {
        int h = raw.IndexOf(header, StringComparison.Ordinal);
        if (h < 0) return null;
        foreach (var line in raw[(h + header.Length)..].Split('\n'))
        {
            var t = line.Trim();
            if (t.StartsWith(key + ":")) return t[(key.Length + 1)..].Trim();
            if (t.StartsWith("---")) break;
        }
        return null;
    }
}

public static class Matcher
{
    private static readonly Regex UuidRx = new(
        "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", RegexOptions.Compiled);

    public static readonly HashSet<string> AudioExts =
        new(StringComparer.OrdinalIgnoreCase) { "m4a", "mp3", "wav", "aac", "flac", "aiff", "aif", "caf" };
    public static readonly HashSet<string> MetaExts =
        new(StringComparer.OrdinalIgnoreCase) { "txt", "json" };

    public static List<string> Uuids(string s) =>
        UuidRx.Matches(s).Select(x => x.Value).ToList();

    public static string NormalizeStem(string name)
    {
        var s = Path.GetFileNameWithoutExtension(name);
        var ext = Path.GetExtension(s);
        if (AudioExts.Contains(ext.TrimStart('.'))) s = Path.GetFileNameWithoutExtension(s);
        s = s.ToLowerInvariant();
        var norm = s.Normalize(NormalizationForm.FormD);
        var sb = new StringBuilder(norm.Length);
        foreach (char c in norm) if (System.Globalization.CharUnicodeInfo.GetUnicodeCategory(c) != System.Globalization.UnicodeCategory.NonSpacingMark) sb.Append(c);
        s = sb.ToString().Normalize(NormalizationForm.FormC);
        s = Regex.Replace(s, "[^a-z0-9]+", "-");
        return s.Trim('-');
    }

    public static List<(string Audio, SunoMeta? Meta)> PairTracks(IEnumerable<string> audios, IEnumerable<string> metaFiles)
    {
        var parsed = new List<(string Path, SunoMeta Meta)>();
        foreach (var u in metaFiles)
        {
            var m = SunoMeta.Parse(u);
            if (m != null) parsed.Add((u, m));
        }
        var byStem = new Dictionary<string, SunoMeta>();
        var byUuid = new Dictionary<string, SunoMeta>();
        foreach (var (path, meta) in parsed)
        {
            byStem[NormalizeStem(Path.GetFileName(path))] = meta;
            foreach (var u in Uuids(meta.SunoId)) byUuid[u] = meta;
            foreach (var u in Uuids(Path.GetFileName(path))) byUuid[u] = meta;
        }
        var result = new List<(string, SunoMeta?)>();
        foreach (var a in audios)
        {
            var file = Path.GetFileName(a);
            if (byStem.TryGetValue(NormalizeStem(file), out var m1)) { result.Add((a, m1)); continue; }
            SunoMeta? mu = null;
            foreach (var u in Uuids(file)) if (byUuid.TryGetValue(u, out mu)) break;
            if (mu != null) { result.Add((a, mu)); continue; }
            var stem = NormalizeStem(file);
            var mt = parsed.Select(p => NormalizeStem(p.Meta.Title)).Where(x => x.Length > 0)
                .Select((x, i) => (x, meta: parsed[i].Meta))
                .FirstOrDefault(t => t.x.Length > 0 && (stem.Contains(t.x) || t.x.Contains(stem)));
            result.Add((a, mt.meta));
        }
        return result;
    }
}
