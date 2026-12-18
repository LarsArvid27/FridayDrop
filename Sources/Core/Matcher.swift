import Foundation

enum VideoKind: String, Codable {
    case official, video, visualizer, audio, lyric, other

    var isVideoclip: Bool { self == .official || self == .video }

    var label: String {
        switch self {
        case .visualizer: return "visualizer"
        case .lyric: return L("lyric video", "lyric video")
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
        /// Uploaded by the artist (own channel, VEVO or "Artist - Topic").
        var ownChannel: Bool = true
    }

    /// Every name in the credit: "Bad Bunny & Ozuna ft. X" → ["badbunny", "ozuna", "x"].
    static func artistNames(_ artist: String) -> [String] {
        let parts = artist.replacingRegex(#"\s*(,|&|\+|\bx\b|\by\b|\band\b|\bwith\b|\bcon\b|\bft\.?|\bfeat\.?|\bfeaturing\b|\bvs\.?)\s*"#, with: "|")
            .components(separatedBy: "|")
        var names = parts.map { compact($0) }.filter { !$0.isEmpty }
        let whole = compact(artist)
        if !whole.isEmpty { names.append(whole) }
        return names
    }

    /// True for "Ozuna", "OzunaVEVO", "Ozuna Official", "Ozuna - Topic"; false for "Ozo Vibes Daily" or "Bad Bunny jr".
    static func isOwnChannel(_ channel: String, artist: String) -> Bool {
        // Collaborations: YouTube shows "Natanael Cano and 4 more" / "Natanael Cano y 4 más",
        // or lists the channels: "Natanael Cano, Tito Double P". Any of them counts.
        let trimmedCollab = channel.replacingRegex(#"\s+(and|y|e|et|und|&)\s+\d+\s+(more|others?|más|mas|otros?|plus|autres|weitere)\s*$"#, with: "")
        let parts = trimmedCollab.components(separatedBy: CharacterSet(charactersIn: ",&")).map { $0.trimmed }.filter { !$0.isEmpty }
        if parts.count > 1 || trimmedCollab != channel {
            return parts.contains { singleChannelIsOwn($0, artist: artist) }
        }
        return singleChannelIsOwn(channel, artist: artist)
    }

    private static func singleChannelIsOwn(_ channel: String, artist: String) -> Bool {
        var ch = channel.lowercased()
        for suffix in [" - topic", "- topic", " topic"] where ch.hasSuffix(suffix) { ch = String(ch.dropLast(suffix.count)) }
        let cc = compact(ch)
        if cc.isEmpty { return false }
        var variants = [cc]
        // Strip endings one after another: "lisaofficialvevo" → "lisaofficial" → "lisa".
        var stripped = cc
        var changed = true
        while changed {
            changed = false
            for suffix in ["vevo", "official", "oficial", "music", "musica", "tv", "channel"] where stripped.hasSuffix(suffix) && stripped.count > suffix.count + 1 {
                stripped = String(stripped.dropLast(suffix.count))
                variants.append(stripped)
                changed = true
            }
        }
        for prefix in ["official", "oficial"] where cc.hasPrefix(prefix) && cc.count > prefix.count + 1 {
            variants.append(String(cc.dropFirst(prefix.count)))
        }
        let names = Set(artistNames(artist))
        if variants.contains(where: { names.contains($0) }) { return true }
        // Official label channels that post their artists' videos.
        return trustedLabels.contains { cc.hasPrefix($0) }
    }

    static let trustedLabels = [
        "sonymusic", "universalmusic", "warnermusic", "lloud", "hybelabels", "smtown", "1thek", "jypentertainment",
        "ygentertainment", "columbiarecords", "rcarecords", "atlanticrecords", "interscope", "republicrecords",
        "epicrecords", "legacyrecordings", "capitolrecords", "islandrecords", "defjam", "parlophone", "elektra",
    ]

    /// The song part of a video title: "LISA - Christmas Came Early (Visualizer)" → "Christmas Came Early".
    static func songPart(of title: String) -> String? {
        var t = title
        if let r = t.range(of: " - ") ?? t.range(of: " – ") ?? t.range(of: " — ") { t = String(t[r.upperBound...]) }
        t = t.replacingRegex(#"\s*[\(\[][^\)\]]*[\)\]]"#, with: "")
        t = t.replacingRegex(#"\s*[|/].*$"#, with: "")
        let cleaned = SongItem.cleanPart(t, stripClosingBracket: true)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// The list has extra words ("Christmas Came Early This Year") and the title has the start of it ("Christmas Came Early").
    static func titleIsShorterName(_ song: String, title: String) -> Bool {
        guard let part = songPart(of: title) else { return false }
        let p = compact(part), s = compact(coreSong(song))
        guard p.count >= 6, !s.isEmpty, s.hasPrefix(p) else { return false }
        return Double(p.count) / Double(s.count) >= 0.6
    }

    /// When the song name in the list has a typo, the spelling used in the video title ("Moster Inc." → "Monster Inc.").
    static func correctedName(song: String, title: String) -> String? {
        if titleIsShorterName(song, title: title), let part = songPart(of: title), compact(part) != compact(song) {
            return part
        }
        let core = coreSong(song)
        let target = compact(core)
        guard !target.isEmpty else { return nil }
        var t = title
        if let r = t.range(of: " - ") ?? t.range(of: " – ") ?? t.range(of: " — ") { t = String(t[r.upperBound...]) }
        t = t.replacingRegex(#"\s*[\(\[][^\)\]]*[\)\]]"#, with: "")
        let tokens = t.split(separator: " ").map(String.init).filter { !compact($0).isEmpty }
        let n = max(1, words(core).count)
        var best: (Int, String)? = nil
        for len in max(1, n - 1)...(n + 1) where len <= tokens.count {
            for start in 0...(tokens.count - len) {
                let cand = tokens[start..<(start + len)].joined(separator: " ")
                let d = editDistance(Array(compact(cand)), Array(target))
                if best == nil || d < best!.0 { best = (d, cand) }
            }
        }
        guard let found = best, found.0 > 0, found.0 <= allowedEdits(target.count) else { return nil }
        let cleaned = found.1.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”«»'‘’|,").union(.whitespaces))
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Minimum score for a candidate to count as the song at all.
    static let threshold: Double = 0.5

    static let negative = [
        "behind the scenes", "making of", "detras de camaras", "reaction", "reaccion", "karaoke",
        "sped up", "slowed", "nightcore", "8d audio", "instrumental", "tutorial", "fan made", "fanmade",
        "teaser", "trailer", "snippet", "preview", "interview", "entrevista", "shorts", "#shorts",
        "piano version", "guitar cover", "drum cover", "bass cover", "acoustic cover",
        "everything you missed", "you missed", "breakdown", "explained", "easter eggs", "easter egg",
        "theories", "theory", "analysis", "review", "reacts", "reacting", "first time hearing", "lo que no viste"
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
        if titleIsShorterName(song, title: title) { return (0.85, true) }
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
            if d > 45 * 60 { return nil }
        }
        let (sm, fuzzy) = songMatch(song, in: title)
        if sm < 0.6 { return nil }
        // Very long uploads are usually full albums or streams, unless the title is exactly the song (e.g. Pink Floyd).
        if let d = c.duration, d > 15 * 60, sm < 1 { return nil }

        let pa = primaryArtist(artist)
        let artistInTitle = fraction(of: pa, in: title)
        let artistInChannel = max(fraction(of: pa, in: c.channel), compact(c.channel).contains(compact(pa)) && !compact(pa).isEmpty ? 1 : 0)
        let artistScore = max(artistInTitle, artistInChannel)
        if artistScore < 0.5 { return nil }

        var k = kind(of: c)
        let own = isOwnChannel(c.channel, artist: artist)
        // "Dogs (Early Version Rough Mix)" with no artist in the title: YouTube's audio track, not a videoclip.
        if k == .video && artistInTitle < 0.5 { k = .audio }
        // A plain "Artist - Song" upload is only the videoclip on the artist's own / VEVO channel.
        if k == .video && !own { k = .other }

        var score = sm * 0.5 + artistScore * 0.3
        switch k {
        case .official: score += 0.6
        case .video: score += 0.45
        case .visualizer: score += 0.25
        case .audio: score += 0.2
        case .lyric: score += 0.05
        case .other: score += 0.1
        }
        if own { score += 0.3 } else if k.isVideoclip { score -= 0.2 }
        // Extra words in the title (remix, versions…) that the song doesn't have.
        for extra in ["remix", "version", "versión", "acoustic", "acustico", "live", "en vivo", "edit", "mix", "sessions", "session"] {
            let e = " " + norm(extra) + " "
            if tnorm.contains(e) && !songNorm.contains(e) { score -= 0.25 }
        }
        score -= Double(c.index) * 0.01
        if score < threshold { return nil }
        return Result(score: score, fuzzy: fuzzy, kind: k, ownChannel: own)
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
            else if r.kind == .visualizer || r.kind == .lyric || r.kind == .audio { alts.append(Pick(candidate: c, result: r)) }
        }
        clips.sort { $0.result.score > $1.result.score }
        // Stand-in order: visualizer, then lyric video, then the audio with the cover.
        func rank(_ k: VideoKind) -> Int { k == .visualizer ? 0 : (k == .lyric ? 1 : 2) }
        alts.sort { a, b in
            if a.result.kind != b.result.kind { return rank(a.result.kind) < rank(b.result.kind) }
            return a.result.score > b.result.score
        }
        return (clips.first, alts.first)
    }
}
