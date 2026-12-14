// SunoForge — convertisseur MP3 avec métadonnées Suno, pochettes et traitement par lots.
// v1.0 — Swift/AppKit natif, encodeur LAME lié statiquement, zéro dépendance runtime.
import AppKit
import AVFoundation
import CoreMedia
import Foundation
import UniformTypeIdentifiers

let kAppVersion = "1.0"
let kAudioExts: Set<String> = ["m4a", "mp3", "wav", "aac", "flac", "aiff", "aif", "caf"]
let kMetaExts: Set<String> = ["txt", "json"]

// MARK: - Métadonnées Suno

struct SunoMeta {
    var title = ""
    var artist = ""
    var album = ""
    var genre = ""
    var year = ""
    var lyrics = ""
    var coverURLs: [String] = []
    var sunoID = ""
    var style = ""
    var sourceName = ""
}

func cleanSunoText(_ s: String) -> String {
    // L'export txt échappe les crochets façon markdown : \[Verse\]
    return s.replacingOccurrences(of: "\\[", with: "[").replacingOccurrences(of: "\\]", with: "]")
}

func extractJSONObject(_ s: String) -> String? {
    guard let first = s.firstIndex(of: "{") else { return nil }
    var depth = 0, inStr = false, esc = false
    var i = first
    while i < s.endIndex {
        let c = s[i]
        if esc { esc = false }
        else if c == "\\" && inStr { esc = true }
        else if c == "\"" { inStr.toggle() }
        else if !inStr {
            if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 { return String(s[first...i]) }
            }
        }
        i = s.index(after: i)
    }
    return nil
}

func parseSunoMeta(from url: URL) -> SunoMeta? {
    guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    var m = SunoMeta()
    m.sourceName = url.lastPathComponent

    // 1) JSON « Raw API Response » si présent
    if let jsonText = extractJSONObject(raw), let data = jsonText.data(using: .utf8),
       let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
        m.title = (obj["title"] as? String) ?? ""
        m.artist = (obj["display_name"] as? String) ?? (obj["handle"] as? String) ?? ""
        m.sunoID = (obj["id"] as? String) ?? ""
        if let created = obj["created_at"] as? String, created.count >= 4 {
            m.year = String(created.prefix(4))
        }
        if let md = obj["metadata"] as? [String: Any] {
            m.style = (md["tags"] as? String) ?? ""
            m.lyrics = cleanSunoText((md["prompt"] as? String) ?? "")
        }
        if let dt = obj["display_tags"] as? String, !dt.isEmpty { m.genre = dt }
        else { m.genre = String(m.style.prefix(200)) }
        if let albums = obj["albums"] as? [[String: Any]], let first = albums.first,
           let an = first["name"] as? String { m.album = an }
        var urls: [String] = []
        if let u = obj["image_large_url"] as? String, !u.isEmpty { urls.append(u) }
        if let u = obj["image_url"] as? String, !u.isEmpty { urls.append(u) }
        m.coverURLs = urls
    }

    // 2) Compléter avec les sections en texte clair
    func sectionValue(_ header: String, _ key: String) -> String? {
        guard let hRange = raw.range(of: header) else { return nil }
        let after = raw[hRange.upperBound...]
        for line in after.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(key + ":") {
                return String(t.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
            }
            if t.hasPrefix("---") { break }
        }
        return nil
    }
    if m.title.isEmpty { m.title = sectionValue("--- Track Information ---", "Title") ?? "" }
    if m.artist.isEmpty { m.artist = sectionValue("--- Track Information ---", "Artist") ?? "" }
    if m.sunoID.isEmpty { m.sunoID = sectionValue("--- Creation Details ---", "Track ID") ?? "" }
    if m.coverURLs.isEmpty, let r = raw.range(of: "Cover Art URL:") {
        let after = raw[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let line = String(after.split(separator: "\n", maxSplits: 1).first ?? "")
            .trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("http") { m.coverURLs = [line] }
    }
    if m.lyrics.isEmpty, let lr = raw.range(of: "--- Lyrics ---") {
        let after = raw[lr.upperBound...]
        let end = after.range(of: "Cover Art URL:")?.lowerBound ?? after.endIndex
        m.lyrics = cleanSunoText(String(after[..<end]).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    if m.title.isEmpty && m.sunoID.isEmpty { return nil }
    return m
}

let kUUIDRegex = try! NSRegularExpression(pattern: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
func uuids(in s: String) -> [String] {
    kUUIDRegex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }
}

func normalizeStem(_ name: String) -> String {
    var s = (name as NSString).deletingPathExtension
    let lower = s.lowercased()
    if kAudioExts.contains((lower as NSString).pathExtension) {
        s = (s as NSString).deletingPathExtension
    }
    s = s.lowercased()
        .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
    return s.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
}

// Associe chaque audio à sa métadonnée : tige de nom, puis UUID, puis titre.
func pairTracks(audios: [URL], metas: [URL]) -> [(audio: URL, meta: SunoMeta?)] {
    var parsed: [(url: URL, meta: SunoMeta)] = []
    for u in metas { if let m = parseSunoMeta(from: u) { parsed.append((u, m)) } }
    var byStem: [String: SunoMeta] = [:]
    var byUUID: [String: SunoMeta] = [:]
    for p in parsed {
        byStem[normalizeStem(p.url.lastPathComponent)] = p.meta
        for u in uuids(in: p.meta.sunoID) { byUUID[u] = p.meta }
        for u in uuids(in: p.url.lastPathComponent) { byUUID[u] = p.meta }
    }
    return audios.map { a in
        if let m = byStem[normalizeStem(a.lastPathComponent)] { return (a, m) }
        for u in uuids(in: a.lastPathComponent) { if let m = byUUID[u] { return (a, m) } }
        let stem = normalizeStem(a.lastPathComponent)
        for p in parsed {
            let mt = normalizeStem(p.meta.title)
            if !mt.isEmpty && (stem.contains(mt) || mt.contains(stem)) { return (a, p.meta) }
        }
        return (a, nil)
    }
}

// MARK: - Écrition de tags ID3v2.3

func synchsafe(_ n: Int) -> [UInt8] {
    [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
}

func utf16Bytes(_ s: String) -> Data {
    var d = Data([0xFF, 0xFE]) // BOM LE
    for unit in s.utf16 { d.append(UInt8(unit & 0xFF)); d.append(UInt8(unit >> 8)) }
    return d
}

func frameWrap(_ id: String, _ body: Data) -> Data {
    var f = Data(id.utf8)
    f.append(UInt8((body.count >> 24) & 0xFF)); f.append(UInt8((body.count >> 16) & 0xFF))
    f.append(UInt8((body.count >> 8) & 0xFF));  f.append(UInt8(body.count & 0xFF))
    f.append(contentsOf: [0, 0]); f.append(body)
    return f
}

func id3TextFrame(_ id: String, _ text: String) -> Data {
    frameWrap(id, Data([0x01]) + utf16Bytes(text))
}

func id3TXXXFrame(_ desc: String, _ value: String) -> Data {
    frameWrap("TXXX", Data([0x01]) + utf16Bytes(desc) + Data([0, 0]) + utf16Bytes(value))
}

func id3PictureFrame(_ data: Data, mime: String) -> Data {
    var body = Data()
    body.append(0x00)                                  // encoding ISO-8859-1 pour le MIME
    body.append(Data(mime.utf8)); body.append(0x00)
    body.append(0x03)                                  // front cover
    body.append(0x00)                                  // description vide
    body.append(data)
    return frameWrap("APIC", body)
}

func id3LyricsFrame(_ text: String, lang: String) -> Data {
    var body = Data([0x01])                            // UTF-16
    body.append(Data(lang.utf8))                       // 3 caractères
    body.append(Data([0xFF, 0xFE, 0x00, 0x00]))        // description vide UTF-16
    body.append(utf16Bytes(text))
    return frameWrap("USLT", body)
}

func buildID3Tag(meta: SunoMeta, cover: Data?, coverMime: String) -> Data {
    var frames = Data()
    if !meta.title.isEmpty  { frames.append(id3TextFrame("TIT2", meta.title)) }
    if !meta.artist.isEmpty { frames.append(id3TextFrame("TPE1", meta.artist)) }
    if !meta.artist.isEmpty { frames.append(id3TextFrame("TPE2", meta.artist)) }
    if !meta.album.isEmpty  { frames.append(id3TextFrame("TALB", meta.album)) }
    if !meta.genre.isEmpty  { frames.append(id3TextFrame("TCON", meta.genre)) }
    if !meta.year.isEmpty   { frames.append(id3TextFrame("TYER", meta.year)) }
    frames.append(id3TextFrame("TENC", "SunoForge \(kAppVersion)"))
    if !meta.sunoID.isEmpty { frames.append(id3TXXXFrame("SUNO_ID", meta.sunoID)) }
    if !meta.style.isEmpty  { frames.append(id3TXXXFrame("SUNO_STYLE", String(meta.style.prefix(500)))) }
    if !meta.lyrics.isEmpty { frames.append(id3LyricsFrame(meta.lyrics, lang: "fra")) }
    if let cover = cover { frames.append(id3PictureFrame(cover, mime: coverMime)) }

    var tag = Data("ID3".utf8)
    tag.append(contentsOf: [0x03, 0x00, 0x00])
    tag.append(contentsOf: synchsafe(frames.count))
    tag.append(frames)
    return tag
}

// Retire ID3v2 existant + ID3v1 d'un flux MP3
func stripExistingTags(_ data: Data) -> Data {
    var start = 0
    if data.count > 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 {
        let size = (Int(data[6]) << 21) | (Int(data[7]) << 14) | (Int(data[8]) << 7) | Int(data[9])
        start = 10 + size
    }
    var end = data.count
    if end - start > 128 {
        let tail = data.subdata(in: (end - 128)..<end)
        if tail.prefix(3) == Data("TAG".utf8) { end -= 128 }
    }
    return data.subdata(in: start..<max(start, end))
}

// MARK: - Téléchargement de pochette

func downloadCover(_ urls: [String]) -> (Data, String)? {
    for s in urls {
        guard let u = URL(string: s) else { continue }
        var result: (Data, String)? = nil
        let sem = DispatchSemaphore(value: 0)
        var req = URLRequest(url: u); req.timeoutInterval = 20
        let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let data = data, data.count > 1024 else { return }
            var mime = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
            if !mime.hasPrefix("image/") {
                if data.starts(with: [0xFF, 0xD8]) { mime = "image/jpeg" }
                else if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { mime = "image/png" }
                else { return }
            } else if mime == "image/jpg" { mime = "image/jpeg" }
            result = (data, mime)
        }
        task.resume()
        if sem.wait(timeout: .now() + 30) == .timedOut { task.cancel(); continue }
        if let r = result { return r }
    }
    return nil
}

// MARK: - Encodage MP3 (LAME)

enum EncodeMode: Equatable {
    case cbr(Int)      // kbps
    case vbr(Int)      // qualité -V (0..9)
    var label: String {
        switch self {
        case .cbr(let k): return "\(k) kbps (CBR)"
        case .vbr(let q): return "V\(q) (VBR)"
        }
    }
}

func lameFriendlyRate(_ r: Double) -> Double {
    let all: [Double] = [16000, 22050, 24000, 32000, 44100, 48000]
    return all.min(by: { abs($0 - r) < abs($1 - r) }) ?? 44100
}

struct EncodeError: Error, LocalizedError {
    let msg: String
    var errorDescription: String? { msg }
}

func encodeToMP3(_ input: URL, mode: EncodeMode, progress: (Double) -> Void) throws -> Data {
    // AVAssetReader décode l'Opus-in-MP4 de Suno là où AVAudioFile/afconvert échouent ('pck?').
    let asset = AVURLAsset(url: input)
    guard let at = asset.tracks(withMediaType: .audio).first else {
        throw EncodeError(msg: "aucune piste audio dans le fichier")
    }
    var srcRate = 44100.0
    if let fd = at.formatDescriptions.first,
       let sbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd as! CMFormatDescription) {
        let r = sbd.pointee.mSampleRate
        if r > 0 { srcRate = r }
    }
    let targetRate = lameFriendlyRate(srcRate)

    let rd: AVAssetReader
    do { rd = try AVAssetReader(asset: asset) }
    catch { throw EncodeError(msg: "lecture impossible (\(error.localizedDescription))") }
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: targetRate,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]
    let out = AVAssetReaderAudioMixOutput(audioTracks: [at], audioSettings: settings)
    rd.add(out)
    guard rd.startReading() else {
        throw EncodeError(msg: "décodage impossible: \(rd.error?.localizedDescription ?? "inconnu")")
    }

    let lg = lame_init()!
    defer { lame_close(lg) }
    lame_set_in_samplerate(lg, Int32(targetRate))
    lame_set_num_channels(lg, 2)
    lame_set_quality(lg, 2)                    // -q 2 : excellent, rapide
    switch mode {
    case .cbr(let kbps):
        lame_set_VBR(lg, vbr_off)
        lame_set_brate(lg, Int32(kbps))
    case .vbr(let q):
        lame_set_VBR(lg, vbr_mtrh)
        lame_set_VBR_quality(lg, Float(q))
    }
    guard lame_init_params(lg) >= 0 else { throw EncodeError(msg: "initialisation LAME impossible") }

    var mp3 = Data()
    var mp3Buf = [UInt8](repeating: 0, count: 65536)
    let totalFrames = max(CMTimeGetSeconds(asset.duration) * srcRate, 1)
    var doneFrames = 0.0
    // LAME insère lui-même une trame vide en tête du premier bloc encodé ;
    // on la remplace par la trame Xing/LAME complétée après le flush.

    while let sb = out.copyNextSampleBuffer() {
        let numFrames = CMSampleBufferGetNumSamples(sb)
        guard numFrames > 0, let block = CMSampleBufferGetDataBuffer(sb) else { continue }
        var lengthTotal = 0
        var ptr: UnsafeMutablePointer<CChar>? = nil
        var local: [Int16]? = nil
        if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                       totalLengthOut: &lengthTotal, dataPointerOut: &ptr) != noErr || ptr == nil {
            // données non contiguës : on copie
            local = [Int16](repeating: 0, count: numFrames * 2)
            let st = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: numFrames * 4,
                                               destination: &local!)
            if st != noErr { continue }
        }
        let got: Int32
        if var arr = local {
            got = arr.withUnsafeMutableBufferPointer { p in
                lame_encode_buffer_interleaved(lg, p.baseAddress, Int32(numFrames), &mp3Buf, Int32(mp3Buf.count))
            }
        } else {
            got = ptr!.withMemoryRebound(to: Int16.self, capacity: numFrames * 2) { p in
                lame_encode_buffer_interleaved(lg, p, Int32(numFrames), &mp3Buf, Int32(mp3Buf.count))
            }
        }
        if got < 0 { throw EncodeError(msg: "erreur encodeur LAME (\(got))") }
        mp3.append(contentsOf: mp3Buf[0..<Int(got)])
        doneFrames += Double(numFrames) * (targetRate / srcRate)
        progress(min(doneFrames / totalFrames, 1.0))
    }
    if rd.status == .failed {
        throw EncodeError(msg: "erreur de décodage: \(rd.error?.localizedDescription ?? "inconnu")")
    }
    let gotf = Int(lame_encode_flush_nogap(lg, &mp3Buf, Int32(mp3Buf.count)))
    if gotf > 0 { mp3.append(contentsOf: mp3Buf[0..<gotf]) }
    let tagLen = Int(lame_get_lametag_frame(lg, &mp3Buf, mp3Buf.count))
    if tagLen > 0, tagLen <= mp3.count {
        // trame complétée (nombre de trames/octets réels) → remplace la trame vide de tête
        mp3.replaceSubrange(0..<tagLen, with: mp3Buf[0..<tagLen])
    }
    return mp3
}

// MARK: - Moteur de conversion

func sanitizeFilename(_ s: String) -> String {
    let cleaned = s.replacingOccurrences(of: "[/\\\\:*?\"<>|\\u{0000}-\\u{001F}]", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return cleaned.isEmpty ? "piste" : String(cleaned.prefix(180))
}

struct ConversionResult { let output: URL; let coverOK: Bool; let metaOK: Bool }

func convertTrack(audio: URL, meta: SunoMeta?, outDir: URL, mode: EncodeMode, renameByTitle: Bool,
                  progress: (Double, String) -> Void) throws -> ConversionResult {
    var m = meta ?? SunoMeta()
    if m.title.isEmpty { m.title = audio.deletingPathExtension().lastPathComponent }
    if m.artist.isEmpty { m.artist = "El Gringo" }

    progress(0.0, "pochette…")
    var cover: Data? = nil
    var coverMime = "image/jpeg"
    if !m.coverURLs.isEmpty {
        if let c = downloadCover(m.coverURLs) { cover = c.0; coverMime = c.1 }
    }

    let audioData: Data
    if audio.pathExtension.lowercased() == "mp3" {
        // déjà MP3 : on recopie le flux, on remplace juste les tags
        audioData = stripExistingTags((try? Data(contentsOf: audio)) ?? Data())
        progress(1.0, "tags")
    } else {
        progress(0.02, "encodage…")
        audioData = try encodeToMP3(audio, mode: mode) { p in progress(0.05 + p * 0.9, "encodage…") }
    }

    progress(0.97, "écriture…")
    var out = Data()
    out.append(buildID3Tag(meta: m, cover: cover, coverMime: coverMime))
    out.append(audioData)

    let base = renameByTitle
        ? sanitizeFilename("\(m.artist) - \(m.title)")
        : sanitizeFilename(audio.deletingPathExtension().lastPathComponent)
    var dest = outDir.appendingPathComponent(base + ".mp3")
    var n = 2
    while FileManager.default.fileExists(atPath: dest.path) {
        dest = outDir.appendingPathComponent("\(base) (\(n)).mp3"); n += 1
    }
    try out.write(to: dest)
    return ConversionResult(output: dest, coverOK: cover != nil, metaOK: meta != nil)
}

// MARK: - UI AppKit

final class RowItem: NSObject {
    let audio: URL
    var meta: SunoMeta?
    var status = "en attente"
    init(audio: URL, meta: SunoMeta?) { self.audio = audio; self.meta = meta }
}

let kBitrateOptions: [(String, EncodeMode)] = [
    ("320 kbps (CBR)", .cbr(320)),
    ("256 kbps (CBR)", .cbr(256)),
    ("192 kbps (CBR)", .cbr(192)),
    ("128 kbps (CBR)", .cbr(128)),
    ("V0 — qualité max (VBR)", .vbr(0)),
    ("V2 — standard (VBR)", .vbr(2)),
]

final class DragView: NSView {
    weak var owner: MainWindowController?
    override init(frame: NSRect) { super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let owner = owner else { return false }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        var n = 0
        for u in urls {
            let ext = u.pathExtension.lowercased()
            if kAudioExts.contains(ext) { owner.addAudioRow(u); n += 1 }
            else if kMetaExts.contains(ext) { owner.addMetaFile(u); n += 1 }
        }
        owner.logDropped(n)
        return n > 0
    }
}

final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var rows: [RowItem] = []
    var droppedMetas: [URL] = []
    var tableView: NSTableView!
    var outputLabel: NSTextField!
    var progress: NSProgressIndicator!
    var logView: NSTextView!
    var convertButton: NSButton!
    var bitratePopup: NSPopUpButton!
    var renameCheck: NSButton!
    var statusLabel: NSTextField!
    var outDir: URL?
    var busy = false

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "SunoForge v\(kAppVersion) — Suno → MP3"
        win.minSize = NSSize(width: 720, height: 500)
        self.init(window: win)
        win.delegate = self
        let dv = DragView(frame: NSRect(x: 0, y: 0, width: 860, height: 640))
        dv.owner = self
        dv.registerForDraggedTypes([.fileURL])
        win.contentView = dv
        buildUI()
        loadDefaults()
    }

    func loadDefaults() {
        let d = UserDefaults.standard
        if let p = d.string(forKey: "outDir") { outDir = URL(fileURLWithPath: p) }
        if outDir == nil { outDir = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first }
        let bi = d.integer(forKey: "bitrateIdx")
        bitratePopup.selectItem(at: min(bi, kBitrateOptions.count - 1))
        renameCheck.state = (d.object(forKey: "renameByTitle") == nil || d.bool(forKey: "renameByTitle")) ? .on : .off
        refreshOutputLabel()
    }

    func saveDefaults() {
        let d = UserDefaults.standard
        if let o = outDir { d.set(o.path, forKey: "outDir") }
        d.set(bitratePopup.indexOfSelectedItem, forKey: "bitrateIdx")
        d.set(renameCheck.state == .on, forKey: "renameByTitle")
    }

    func buildUI() {
        guard let cv = window?.contentView else { return }

        let topBar = NSStackView()
        topBar.orientation = .horizontal; topBar.spacing = 10; topBar.translatesAutoresizingMaskIntoConstraints = false
        let addAudio = NSButton(title: "Ajouter des musiques…", target: self, action: #selector(addAudioFiles))
        addAudio.bezelStyle = .rounded
        let addMeta = NSButton(title: "Ajouter métadonnées (.txt/.json)…", target: self, action: #selector(addMetaFiles))
        addMeta.bezelStyle = .rounded
        let pickOut = NSButton(title: "Dossier de sortie…", target: self, action: #selector(pickOutputDir))
        pickOut.bezelStyle = .rounded
        topBar.addArrangedSubview(addAudio)
        topBar.addArrangedSubview(addMeta)
        topBar.addArrangedSubview(pickOut)
        cv.addSubview(topBar)

        outputLabel = NSTextField(labelWithString: "Sortie : —")
        outputLabel.font = NSFont.systemFont(ofSize: 11)
        outputLabel.textColor = .secondaryLabelColor
        outputLabel.lineBreakMode = .byTruncatingMiddle
        outputLabel.translatesAutoresizingMaskIntoConstraints = false
        cv.addSubview(outputLabel)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        tableView = NSTableView()
        tableView.allowsMultipleSelection = true
        tableView.usesAlternatingRowBackgroundColors = true
        for (id, title, w) in [("file", "Fichier", 250), ("title", "Titre", 210),
                               ("meta", "Métadonnée", 80), ("cover", "Pochette", 70), ("status", "État", 180)] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title; col.width = CGFloat(w)
            tableView.addTableColumn(col)
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 22
        scroll.documentView = tableView
        cv.addSubview(scroll)

        let bottomBar = NSStackView()
        bottomBar.orientation = .horizontal; bottomBar.spacing = 10; bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bitratePopup = NSPopUpButton(); bitratePopup.addItems(withTitles: kBitrateOptions.map { $0.0 })
        bitratePopup.controlSize = .small; bitratePopup.font = NSFont.systemFont(ofSize: 11)
        renameCheck = NSButton(checkboxWithTitle: "Renommer en « Artiste – Titre »", target: nil, action: nil)
        renameCheck.controlSize = .small; renameCheck.font = NSFont.systemFont(ofSize: 11)
        convertButton = NSButton(title: "Convertir", target: self, action: #selector(startConversion))
        convertButton.bezelStyle = .rounded; convertButton.keyEquivalent = "\r"
        let clearBtn = NSButton(title: "Vider la liste", target: self, action: #selector(clearList))
        clearBtn.bezelStyle = .rounded
        bottomBar.addArrangedSubview(NSView())
        bottomBar.addArrangedSubview(bitratePopup)
        bottomBar.addArrangedSubview(renameCheck)
        bottomBar.addArrangedSubview(clearBtn)
        bottomBar.addArrangedSubview(convertButton)
        cv.addSubview(bottomBar)

        progress = NSProgressIndicator()
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.style = .bar; progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = 1
        cv.addSubview(progress)

        statusLabel = NSTextField(labelWithString: "Glissez vos fichiers .m4a et .txt ici.")
        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        cv.addSubview(statusLabel)

        let logScroll = NSScrollView()
        logScroll.translatesAutoresizingMaskIntoConstraints = false
        logScroll.borderType = .bezelBorder; logScroll.hasVerticalScroller = true
        logView = NSTextView()
        logView.isEditable = false
        logView.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        logView.minSize = NSSize(width: 0, height: 0)
        logView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        logView.isVerticallyResizable = true
        logView.isHorizontallyResizable = false
        logView.autoresizingMask = [.width]
        logView.textContainer?.widthTracksTextView = true
        logScroll.documentView = logView
        cv.addSubview(logScroll)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: cv.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 14),
            outputLabel.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 6),
            outputLabel.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            outputLabel.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: outputLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -14),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            bottomBar.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            bottomBar.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 14),
            bottomBar.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -14),
            progress.topAnchor.constraint(equalTo: bottomBar.bottomAnchor, constant: 10),
            progress.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            progress.widthAnchor.constraint(equalToConstant: 260),
            statusLabel.centerYAnchor.constraint(equalTo: progress.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: progress.trailingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -14),
            logScroll.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 10),
            logScroll.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 14),
            logScroll.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -14),
            logScroll.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -14),
            logScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
        ])
    }

    // MARK: actions

    @objc func addAudioFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        var added = 0
        for u in panel.urls {
            if u.hasDirectoryPath {
                let kids = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                for k in kids where kAudioExts.contains(k.pathExtension.lowercased()) { addAudio(k); added += 1 }
                for k in kids where kMetaExts.contains(k.pathExtension.lowercased()) { droppedMetas.append(k) }
            } else if kAudioExts.contains(u.pathExtension.lowercased()) { addAudio(u); added += 1 }
        }
        log("+ \(added) fichier(s) audio")
        repair()
    }

    func addAudio(_ url: URL) {
        if rows.contains(where: { $0.audio == url }) { return }
        rows.append(RowItem(audio: url, meta: nil))
    }

    @objc func addMetaFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        var n = 0
        for u in panel.urls {
            if u.hasDirectoryPath {
                let kids = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                for k in kids where kMetaExts.contains(k.pathExtension.lowercased()) { droppedMetas.append(k); n += 1 }
            } else if kMetaExts.contains(u.pathExtension.lowercased()) { droppedMetas.append(u); n += 1 }
        }
        log("+ \(n) fichier(s) de métadonnées")
        repair()
    }

    func repair() {
        let pairs = pairTracks(audios: rows.map { $0.audio }, metas: droppedMetas)
        for (a, m) in pairs {
            if let r = rows.first(where: { $0.audio == a }) { r.meta = m }
        }
        tableView?.reloadData()
        let withMeta = rows.filter { $0.meta != nil }.count
        statusLabel.stringValue = "\(rows.count) piste(s) — \(withMeta) avec métadonnées."
    }

    @objc func pickOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choisir"
        panel.message = "Dossier de sortie des MP3"
        if let c = outDir { panel.directoryURL = c }
        guard panel.runModal() == .OK, let u = panel.url else { return }
        outDir = u
        refreshOutputLabel()
        saveDefaults()
    }

    func refreshOutputLabel() {
        outputLabel.stringValue = "Sortie : " + (outDir?.path ?? "—")
    }

    @objc func clearList() {
        rows.removeAll(); droppedMetas.removeAll()
        tableView.reloadData()
        statusLabel.stringValue = "Liste vidée."
    }

    func log(_ s: String) {
        let line = "[\(Date().formatted(date: .omitted, time: .standard))] \(s)\n"
        DispatchQueue.main.async {
            self.logView.textStorage?.append(NSAttributedString(string: line, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: NSColor.labelColor]))
            self.logView.scrollToEndOfDocument(nil)
        }
    }

    // MARK: conversion

    @objc func startConversion() {
        guard !busy else { return }
        guard !rows.isEmpty else { NSSound.beep(); statusLabel.stringValue = "Ajoutez d'abord des fichiers audio."; return }
        guard let dir = outDir else { NSSound.beep(); statusLabel.stringValue = "Choisissez un dossier de sortie."; return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        saveDefaults()
        busy = true
        convertButton.title = "Conversion…"
        convertButton.isEnabled = false
        progress.doubleValue = 0
        let mode = kBitrateOptions[bitratePopup.indexOfSelectedItem].1
        let rename = renameCheck.state == .on
        let work = rows
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var ok = 0, fail = 0
            for (i, row) in work.enumerated() {
                DispatchQueue.main.async {
                    row.status = "en cours…"
                    self.tableView.reloadData()
                    self.statusLabel.stringValue = "Piste \(i + 1)/\(work.count) : \(row.audio.lastPathComponent)"
                }
                do {
                    let res = try convertTrack(audio: row.audio, meta: row.meta, outDir: dir, mode: mode,
                                              renameByTitle: rename) { p, _ in
                        DispatchQueue.main.async {
                            self.progress.doubleValue = (Double(i) + p) / Double(work.count)
                        }
                    }
                    ok += 1
                    row.status = "✓ " + res.output.lastPathComponent
                    self.log("✓ \(res.output.lastPathComponent)"
                             + (res.metaOK ? "" : "  (sans métadonnées)")
                             + (res.coverOK ? "" : "  (pochette absente)"))
                } catch {
                    fail += 1
                    row.status = "✗ erreur"
                    self.log("✗ \(row.audio.lastPathComponent) : \((error as? EncodeError)?.msg ?? error.localizedDescription)")
                }
                DispatchQueue.main.async { self.tableView.reloadData() }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.convertButton.title = "Convertir"
                self.convertButton.isEnabled = true
                self.progress.doubleValue = 1
                self.statusLabel.stringValue = "Terminé : \(ok) MP3 généré(s)" + (fail > 0 ? ", \(fail) échec(s)" : "") + "."
                let alert = NSAlert()
                alert.messageText = ok > 0 ? "\(ok) fichier(s) MP3 générés" : "Aucun fichier généré"
                alert.informativeText = "Sortie : \(dir.path)" + (fail > 0 ? "\n\(fail) échec(s) — voir le journal." : "")
                alert.addButton(withTitle: "Ouvrir le dossier")
                alert.addButton(withTitle: "Fermer")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
            }
        }
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let r = rows[row]
        switch tableColumn?.identifier.rawValue {
        case "file":   return r.audio.lastPathComponent
        case "title":  return r.meta.map { "\($0.artist) — \($0.title)" } ?? "—"
        case "meta":   return r.meta != nil ? "✓" : "—"
        case "cover":  return (r.meta?.coverURLs.isEmpty == false) ? "✓" : "—"
        case "status": return r.status
        default: return nil
        }
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    func addAudioRow(_ u: URL) { addAudio(u) }
    func addMetaFile(_ u: URL) { droppedMetas.append(u) }
    func logDropped(_ n: Int) { log("+ \(n) fichier(s) déposé(s)"); repair() }
}

// MARK: - Mode CLI (tests / automatisation)

func runCLI(_ args: [String]) -> Int32 {
    func val(_ key: String) -> String? {
        guard let i = args.firstIndex(of: key) else { return nil }
        return args.indices.contains(i + 1) ? args[i + 1] : nil
    }
    guard let audioPath = val("--audio"), let outPath = val("--out") else {
        FileHandle.standardError.write("usage: SunoForge --cli --audio F[,F…] [--meta F[,F…]] --out DIR [--bitrate 320|256|192|128|v0|v2] [--name title|source]\n".data(using: .utf8)!)
        return 2
    }
    var metaFiles = [URL]()
    var i = 0
    while i < args.count {
        if args[i] == "--meta", i + 1 < args.count {
            metaFiles += args[i + 1].split(separator: ",").map { URL(fileURLWithPath: String($0)) }
        }
        i += 1
    }
    let audioURLs = audioPath.split(separator: ",").map { URL(fileURLWithPath: String($0)) }
    var mode: EncodeMode = .cbr(320)
    if let b = val("--bitrate") {
        switch b.lowercased() {
        case "v0": mode = .vbr(0)
        case "v2": mode = .vbr(2)
        default: mode = .cbr(Int(b) ?? 320)
        }
    }
    let rename = val("--name") != "source"
    let outDir = URL(fileURLWithPath: outPath)
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let pairs = pairTracks(audios: audioURLs, metas: metaFiles)
    var code: Int32 = 0
    for (a, m) in pairs {
        do {
            let res = try convertTrack(audio: a, meta: m, outDir: outDir, mode: mode, renameByTitle: rename) { _, _ in }
            print("OK \(res.output.path) cover=\(res.coverOK) meta=\(res.metaOK)")
        } catch {
            print("ERR \(a.path) \((error as? EncodeError)?.msg ?? error.localizedDescription)")
            code = 1
        }
    }
    return code
}

// MARK: - Bootstrap

let cliArgs = CommandLine.arguments
if cliArgs.contains("--cli") {
    exit(runCLI(cliArgs))
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let me = Bundle.main.bundleIdentifier ?? "eu.del-aguila.sunoforge"
let running = NSRunningApplication.runningApplications(withBundleIdentifier: me)
if running.count > 1 { running.first?.activate(); exit(0) }

// menu minimal (Cmd+Q)
let mainMenu = NSMenu()
let appItem = NSMenuItem()
mainMenu.addItem(appItem)
let appMenu = NSMenu()
appMenu.addItem(withTitle: "Quitter SunoForge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
appItem.submenu = appMenu
app.mainMenu = mainMenu

let controller = MainWindowController()
controller.showWindow(nil)
app.activate(ignoringOtherApps: true)
app.run()
