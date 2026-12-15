using System.Text;

namespace SunoForge;

// Écrivain ID3v2.3 — même comportement que la version macOS (Swift).
public static class Id3
{
    private static byte[] Synchsafe(int n) => new[]
    {
        (byte)((n >> 21) & 0x7F), (byte)((n >> 14) & 0x7F), (byte)((n >> 7) & 0x7F), (byte)(n & 0x7F)
    };

    private static byte[] Utf16Bytes(string s)
    {
        var le = Encoding.Unicode.GetBytes(s);
        var d = new byte[le.Length + 2];
        d[0] = 0xFF; d[1] = 0xFE;
        Array.Copy(le, 0, d, 2, le.Length);
        return d;
    }

    private static byte[] Frame(string id, byte[] body)
    {
        var f = new List<byte>(Encoding.ASCII.GetBytes(id));
        f.Add((byte)((body.Length >> 24) & 0xFF)); f.Add((byte)((body.Length >> 16) & 0xFF));
        f.Add((byte)((body.Length >> 8) & 0xFF)); f.Add((byte)(body.Length & 0xFF));
        f.Add(0); f.Add(0);
        f.AddRange(body);
        return f.ToArray();
    }

    private static byte[] TextFrame(string id, string text)
    {
        var body = new List<byte> { 0x01 }; // UTF-16 avec BOM
        body.AddRange(Utf16Bytes(text));
        return Frame(id, body.ToArray());
    }

    private static byte[] TxxxFrame(string desc, string value)
    {
        var body = new List<byte> { 0x01 };
        body.AddRange(Utf16Bytes(desc));
        body.AddRange(new byte[] { 0, 0 });
        body.AddRange(Utf16Bytes(value));
        return Frame("TXXX", body.ToArray());
    }

    private static byte[] PictureFrame(byte[] data, string mime)
    {
        var body = new List<byte>();
        body.Add(0x00); // encoding ISO-8859-1 pour le MIME
        body.AddRange(Encoding.ASCII.GetBytes(mime)); body.Add(0x00);
        body.Add(0x03); // front cover
        body.Add(0x00); // description vide
        body.AddRange(data);
        return Frame("APIC", body.ToArray());
    }

    private static byte[] LyricsFrame(string text, string lang)
    {
        var body = new List<byte> { 0x01 }; // UTF-16
        body.AddRange(Encoding.ASCII.GetBytes(lang)); // 3 caractères
        body.AddRange(new byte[] { 0xFF, 0xFE, 0x00, 0x00 }); // description vide UTF-16
        body.AddRange(Utf16Bytes(text));
        return Frame("USLT", body.ToArray());
    }

    public static byte[] Build(SunoMeta m, byte[]? cover, string coverMime)
    {
        var frames = new List<byte>();
        void Add(byte[] f) => frames.AddRange(f);
        if (m.Title.Length > 0) Add(TextFrame("TIT2", m.Title));
        if (m.Artist.Length > 0) { Add(TextFrame("TPE1", m.Artist)); Add(TextFrame("TPE2", m.Artist)); }
        if (m.Album.Length > 0) Add(TextFrame("TALB", m.Album));
        if (m.Genre.Length > 0) Add(TextFrame("TCON", m.Genre));
        if (m.Year.Length > 0) Add(TextFrame("TYER", m.Year));
        if (m.TrackNo.Length > 0) Add(TextFrame("TRCK", m.TrackNo));
        Add(TextFrame("TENC", "SunoForge 1.1"));
        if (m.SunoId.Length > 0) Add(TxxxFrame("SUNO_ID", m.SunoId));
        if (m.Style.Length > 0) Add(TxxxFrame("SUNO_STYLE", m.Style.Length > 500 ? m.Style[..500] : m.Style));
        if (m.Lyrics.Length > 0) Add(LyricsFrame(m.Lyrics, "fra"));
        if (cover != null) Add(PictureFrame(cover, coverMime));

        var tag = new List<byte>(Encoding.ASCII.GetBytes("ID3"));
        tag.AddRange(new byte[] { 0x03, 0x00, 0x00 });
        tag.AddRange(Synchsafe(frames.Count));
        tag.AddRange(frames);
        return tag.ToArray();
    }

    // Retire ID3v2 existant + ID3v1 d'un flux MP3
    public static byte[] StripExistingTags(byte[] data)
    {
        int start = 0;
        if (data.Length > 10 && data[0] == 0x49 && data[1] == 0x44 && data[2] == 0x33)
        {
            int size = (data[6] << 21) | (data[7] << 14) | (data[8] << 7) | data[9];
            start = 10 + size;
        }
        int end = data.Length;
        if (end - start > 128)
        {
            if (data[end - 128] == 'T' && data[end - 127] == 'A' && data[end - 126] == 'G')
                end -= 128;
        }
        var outBuf = new byte[Math.Max(0, end - start)];
        Array.Copy(data, start, outBuf, 0, outBuf.Length);
        return outBuf;
    }
}
