import Foundation

enum VideoKind: String, Codable {
    case official, video, visualizer, audio, lyric, other

    var isVideoclip: Bool { self == .official || self == .video }

    var label: String {
        switch self {
        case .visualizer: return "visualizer"
        case .audio: return L("audio version with the cover", "la versión con la portada")
        default: return "video"
        }
    }
}

struct Candidate: Equatable {
    var id: String
    var title: String
    var channel: String
    var duration: Double?
    var upcoming: Bool = false
    var index: Int = 0
}

enum Matcher {
    struct Result {
        var score: Double
        var fuzzy: Bool
        var kind: VideoKind
    }

    /// Minimum score for a candidate to count as the song at all.
    static let threshold: Double = 0.5

    static let negative = [
        "behind the scenes", "making of", "detras de camaras", "reaction", "reaccion", "karaoke",
        "sped up", "slowed", "nightcore", "8d audio", "instrumental", "tutorial", "fan made", "fanmade",
        "teaser", "trailer", "snippet", "preview", "interview", "entrevista", "shorts", "#shorts",
        "piano version", "guitar cover", "drum cover", "bass cover", "acoustic cover"
    ]

    static let officialMarkers = [
        "official music video", "official video", "official mv", "music video", "videoclip oficial",
        "video oficial", "videoclip", "video clip", "offizielles musikvideo", "clip officiel", "(mv)", "[mv]", " mv "
    ]

    // MARK: Text helpers

    static func norm(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "$", with: "s")
        var out = ""
        for ch in folded {
            if ch.isLetter || ch.isNumber { out.append(ch) } else if ch == "'" || ch == "’" { continue } else { out.append(" ") }
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    static func words(_ s: String) -> [String] { norm(s).split(separator: " ").map(String.init) }

    static func compact(_ s: String) -> String { norm(s).replacingOccurrences(of: " ", with: "") }

    /// "Bad Bunny ft. X" → "Bad Bunny"; "Carlos Vives y Juanes" → "Carlos Vives".
    static func primaryArtist(_ artist: String) -> String {
        var a = artist.replacingRegex(#"\s*[\(\[](feat\.?|ft\.?|featuring|with|con)\s[^\)\]]*[\)\]]"#, with: "")
        a = a.replacingRegex(#"\s+(feat\.?|ft\.?|featuring)\s.*$"#, with: "")
        for sep in [" & ", " x ", " X ", ", ", " y ", " and ", " with ", " con ", " vs ", " vs. "] {
            if let r = a.range(of: sep) { a = String(a[..<r.lowerBound]) }
        }
        return a.trimmed
    }

    /// Song without "(feat. …)", "(From the Motion Picture …)", "[Remastered]" etc.
    static func coreSong(_ song: String) -> String {
        var s = song.replacingRegex(#"\s*[\(\[](feat\.?|ft\.?|featuring|with|con|from|prod\.?|remaster(ed)?|de la pel[ií]cula|del film)[^\)\]]*[\)\]]"#, with: "")
        s = s.replacingRegex(#"\s+(feat\.?|ft\.?|featuring)\s.*$"#, with: "")
        let c = s.trimmed
        return c.isEmpty ? song : c
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    /// Smallest edit distance between `needle` and any substring of `hay`.
    static func substringDistance(_ needle: String, in hay: String) -> Int {
        let n = Array(needle), h = Array(hay)
        if n.isEmpty { return 0 }
        if h.isEmpty { return n.count }
        var prev = [Int](repeating: 0, count: h.count + 1)
        var cur = [Int](repeating: 0, count: h.count + 1)
        for i in 1...n.count {
            cur[0] = i
            for j in 1...h.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (n[i - 1] == h[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev.min() ?? n.count
    }

    static func allowedEdits(_ length: Int) -> Int {
        if length <= 4 { return 0 }
        if length <= 8 { return 1 }
        return min(3, length / 6)
    }

    /// Fraction of the words of `phrase` found in `text`.
    static func fraction(of phrase: String, in text: String) -> Double {
        let w = words(phrase)
        if w.isEmpty { return 1 }
        let t = Set(words(text))
        return Double(w.filter { t.contains($0) }.count) / Double(w.count)
    }

    /// How well the song name is in the title: 1 exact, <1 partial. `fuzzy` = matched with typos.
    static func songMatch(_ song: String, in title: String) -> (Double, Bool) {
        let core = coreSong(song)
        let cs = compact(core)
        let ct = compact(title)
        if cs.isEmpty { return (0, false) }
        if ct.contains(cs) { return (1, false) }
        let f = fraction(of: core, in: title)
        if f >= 0.99 { return (1, false) }
        let d = substringDistance(cs, in: ct)
        if d <= allowedEdits(cs.count) { return (0.9, true) }
        return (f * 0.8, f >= 0.75)
    }

    static func kind(of c: Candidate) -> VideoKind {
        let t = " " + norm(c.title) + " "
        let raw = c.title.lowercased()
        let ch = c.channel.lowercased()
        if t.contains(" lyric") || t.contains(" letra ") || t.contains(" lyrics ") || t.contains(" lyric video ") { return .lyric }
        if t.contains(" visualizer ") || t.contains(" visualiser ") || t.contains(" visualizador ") { return .visualizer }
        for m in officialMarkers where (" " + raw + " ").contains(m) || t.contains(" " + norm(m) + " ") {
            if !norm(m).isEmpty { return .official }
        }
        if ch.hasSuffix(" - topic") || ch.hasSuffix("- topic") { return .audio }
        if t.contains(" official audio ") || t.contains(" audio oficial ") || t.contains(" audio ") || t.contains(" cover art ") || t.contains(" art track ") { return .audio }
        if t.contains(" performance video ") || t.contains(" live ") || t.contains(" en vivo ") || t.contains(" directo ") { return .other }
        return .video
    }

    /// Scores one search result for "artist – song". nil = not this song.
    static func evaluate(_ c: Candidate, artist: String, song: String) -> Result? {
        let title = c.title
        let tnorm = " " + norm(title) + " "
        // Skip obviously wrong things (unless the song itself says so).
        let songNorm = " " + norm(song) + " "
        for n in negative where tnorm.contains(" " + norm(n) + " ") && !songNorm.contains(" " + norm(n) + " ") {
            return nil
        }
        if tnorm.contains(" cover ") && !songNorm.contains(" cover ") {
            // "cover" alone usually means someone else singing it.
            if !(tnorm.contains(" cover art ")) { return nil }
        }
        if let d = c.duration {
            if d > 0 && d < 45 { return nil }
            if d > 15 * 60 { return nil }
        }
        let (sm, fuzzy) = songMatch(song, in: title)
        if sm < 0.6 { return nil }

        let pa = primaryArtist(artist)
        let artistInTitle = fraction(of: pa, in: title)
        let artistInChannel = max(fraction(of: pa, in: c.channel), compact(c.channel).contains(compact(pa)) && !compact(pa).isEmpty ? 1 : 0)
        let artistScore = max(artistInTitle, artistInChannel)
        if artistScore < 0.5 { return nil }

        var k = kind(of: c)
        // A plain "Artist - Song" upload on the artist's own / VEVO channel is normally the videoclip.
        if k == .video {
            let chc = compact(c.channel)
            let own = artistInChannel >= 0.99 || chc.hasSuffix("vevo")
            if !own { k = .other }
        }

        var score = sm * 0.5 + artistScore * 0.3
        switch k {
        case .official: score += 0.6
        case .video: score += 0.45
        case .visualizer: score += 0.25
        case .audio: score += 0.2
        case .lyric: score += 0.05
        case .other: score += 0.1
        }
        if c.channel.lowercased().hasSuffix("vevo") { score += 0.05 }
        // Extra words in the title (remix, versions…) that the song doesn't have.
        for extra in ["remix", "version", "versión", "acoustic", "acustico", "live", "en vivo", "edit", "mix", "sessions", "session"] {
            let e = " " + norm(extra) + " "
            if tnorm.contains(e) && !songNorm.contains(e) { score -= 0.25 }
        }
        score -= Double(c.index) * 0.01
        if score < threshold { return nil }
        return Result(score: score, fuzzy: fuzzy, kind: k)
    }

    struct Pick {
        var candidate: Candidate
        var result: Result
    }

    /// Best videoclip and best stand-in (visualizer, then audio with cover).
    static func choose(_ candidates: [Candidate], artist: String, song: String, excluding: Set<String> = []) -> (clip: Pick?, alternative: Pick?) {
        var clips: [Pick] = []
        var alts: [Pick] = []
        for c in candidates where !excluding.contains(c.id) {
            guard let r = evaluate(c, artist: artist, song: song) else { continue }
            if r.kind.isVideoclip { clips.append(Pick(candidate: c, result: r)) }
            else if r.kind == .visualizer || r.kind == .audio { alts.append(Pick(candidate: c, result: r)) }
        }
        clips.sort { $0.result.score > $1.result.score }
        alts.sort { a, b in
            if a.result.kind != b.result.kind { return a.result.kind == .visualizer }
            return a.result.score > b.result.score
        }
        return (clips.first, alts.first)
    }
}
