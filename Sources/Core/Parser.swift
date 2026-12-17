import Foundation

extension String {
    func replacingRegex(_ pattern: String, with template: String, caseInsensitive: Bool = true) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return self }
        let range = NSRange(startIndex..., in: self)
        return re.stringByReplacingMatches(in: self, options: [], range: range, withTemplate: template)
    }

    func regexRange(_ pattern: String, caseInsensitive: Bool = true) -> Range<String.Index>? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []),
              let m = re.firstMatch(in: self, options: [], range: NSRange(startIndex..., in: self)),
              let r = Range(m.range, in: self) else { return nil }
        return r
    }

    func regexGroup(_ pattern: String, group: Int = 1, caseInsensitive: Bool = true) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []),
              let m = re.firstMatch(in: self, options: [], range: NSRange(startIndex..., in: self)),
              m.numberOfRanges > group,
              let r = Range(m.range(at: group), in: self) else { return nil }
        return String(self[r])
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum ListParser {
    static let releaseTags = "single|album|álbum|ep|lp|sencillo|maxi[- ]?single|mixtape|deluxe|deluxe edition|remixes"

    /// "Focus:" or "Foco:" (any case), with an optional separator before it: "| Focus:", "- foco:", "(Focus:".
    static let focusPattern = #"\s*[|/–—-]?\s*[\(\[]?\s*\bfoc(?:us|o)\s*:\s*"#

    /// A "type" column: "Single", "Single + Vídeo", "Vídeo", "Álbum", "EP + Videoclip"…
    static func isTypeColumn(_ s: String) -> Bool {
        let words = "\(releaseTags)|v[ií]deo|videoclip|video clip|lyric video|visualizer|focus track|audio"
        return s.trimmed.regexRange("^((\(words))\\s*([+&/,]|\\by\\b|\\band\\b)?\\s*)+$") != nil
    }

    /// Tags that mean "this is an album / EP", not a single.
    static let albumTags = "album|álbum|ep|lp|mixtape|deluxe|deluxe edition"

    static let quoteChars = CharacterSet(charactersIn: "\"“”„«»‘’‚'`´")
}

extension SongItem {
    /// Parses a pasted list: one song per line.
    static func parse(_ text: String) -> [SongItem] {
        text.components(separatedBy: .newlines).compactMap { parseLine($0) }
    }

    static func parseLine(_ raw: String) -> SongItem? {
        var line = raw.replacingOccurrences(of: "\u{00A0}", with: " ").trimmed
        if line.isEmpty { return nil }

        // Bullets and numbering: "1. ", "2) ", "- ", "• ", "* ", "· "
        line = line.replacingRegex(#"^(\d+[\.\)]\s*|[-•*·–—]\s+)"#, with: "").trimmed

        // A YouTube link anywhere on the line forces that video.
        var manual: String? = nil
        if let r = line.regexRange(#"(https?://)?(www\.|m\.|music\.)?(youtube\.com|youtu\.be)/\S+"#) {
            let url = String(line[r])
            if youTubeID(from: url) != nil {
                manual = url.hasPrefix("http") ? url : "https://" + url
                line.removeSubrange(r)
                line = line.trimmed
            }
        }

        // Focus / Foco: the rest of the line is the song to download.
        var focus: String? = nil
        if let r = line.regexRange(ListParser.focusPattern) {
            let f = cleanPart(String(line[r.upperBound...]), stripClosingBracket: true)
            if !f.isEmpty { focus = f }
            line = String(line[..<r.lowerBound]).trimmed
        }

        // Split artist and title.
        var artist = ""
        var title = ""
        var isAlbum = false

        // Columns: "Artist<tab>Song<tab>Type" (spreadsheet) or "Artist | Song | Single + Vídeo".
        let columnSep: String? = line.contains("\t") ? "\t" : (line.contains("|") ? "|" : nil)
        var columns: [String] = []
        if let sep = columnSep {
            columns = line.components(separatedBy: sep).map { $0.trimmed }.filter { !$0.isEmpty }
            // "Artist - Song | Single": the pipe only separates the type, the dash separates artist and song.
            if sep == "|", columns.count >= 2, ListParser.isTypeColumn(columns[1]) {
                for c in columns.dropFirst() where c.regexRange("\\b(\(ListParser.albumTags))\\b") != nil { isAlbum = true }
                line = columns[0]
                columns = []
            }
        }
        if columns.count >= 2 {
            artist = columns[0]
            title = columns[1]
            for c in columns.dropFirst(2) {
                if ListParser.isTypeColumn(c) {
                    if c.regexRange("\\b(\(ListParser.albumTags))\\b") != nil { isAlbum = true }
                } else if focus == nil, c.regexRange(#"^foc"#) == nil {
                    title += " " + c
                }
            }
        } else if columns.count == 1 && columnSep == "\t" {
            return nil
        } else if let r = line.regexRange(#"\s+[-–—]+\s+"#) {
            artist = String(line[..<r.lowerBound])
            title = String(line[r.upperBound...])
        } else if let r = line.regexRange(#"\s*[–—]\s*"#) {
            artist = String(line[..<r.lowerBound])
            title = String(line[r.upperBound...])
        } else if let a = line.regexGroup(#"^(.*?)\s*[“"«]"#), let t = line.regexGroup(#"[“"«](.+)[”"»]"#), !a.isEmpty {
            artist = a
            title = t
        } else if let r = line.range(of: " - ") ?? line.range(of: "-") {
            artist = String(line[..<r.lowerBound])
            title = String(line[r.upperBound...])
        } else {
            return nil
        }

        if title.regexRange(#"[|/–—-]\s*(\#(ListParser.albumTags))\s*$"#) != nil
            || title.regexRange(#"[\[(](\#(ListParser.albumTags))[\])]\s*$"#) != nil {
            isAlbum = true
        }
        title = stripReleaseTags(title)
        artist = cleanPart(artist, stripClosingBracket: false)
        title = cleanPart(title, stripClosingBracket: false)
        if artist.isEmpty && title.isEmpty { return nil }
        if title.isEmpty && focus == nil && manual == nil { return nil }

        if let focus {
            return SongItem(artist: artist, song: focus, album: title.isEmpty ? nil : title, manualURL: manual)
        }
        if isAlbum && !title.isEmpty {
            // Album without a focus track yet: keep the album name, the focus can be added later.
            return SongItem(artist: artist, song: "", album: title, manualURL: manual)
        }
        return SongItem(artist: artist, song: title, album: nil, manualURL: manual)
    }

    /// Removes " — Single", " - Álbum", " (EP)", "[Deluxe]", " (Disc 1)" etc. from the end.
    static func stripReleaseTags(_ s: String) -> String {
        var t = s.trimmed
        var changed = true
        while changed {
            let before = t
            t = t.replacingRegex(#"\s*[|/–—-]\s*(\#(ListParser.releaseTags))\s*$"#, with: "")
            t = t.replacingRegex(#"\s*[\[(](\#(ListParser.releaseTags))[\])]\s*$"#, with: "")
            t = t.replacingRegex(#"\s*[\[(](disc|disco|cd)\.?\s*\d+[\])]"#, with: "")
            t = t.replacingRegex(#"\s*[|/–—-]\s*$"#, with: "")
            t = t.trimmed
            changed = t != before
        }
        return t
    }

    /// Trims spaces, separators and wrapping quotes: “No tiene sentido” → No tiene sentido.
    static func cleanPart(_ s: String, stripClosingBracket: Bool) -> String {
        var t = s.trimmed
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "|-–—·•:").union(.whitespaces))
        if stripClosingBracket {
            while let last = t.last, last == ")" || last == "]" {
                let opens = t.filter { $0 == "(" || $0 == "[" }.count
                let closes = t.filter { $0 == ")" || $0 == "]" }.count
                if closes > opens { t.removeLast(); t = t.trimmed } else { break }
            }
        }
        // Remove wrapping quotes (and stray leading/trailing curly quotes).
        var again = true
        while again && t.count >= 1 {
            again = false
            if let f = t.unicodeScalars.first, let l = t.unicodeScalars.last {
                let fq = ListParser.quoteChars.contains(f)
                let lq = ListParser.quoteChars.contains(l)
                if fq && lq && t.count >= 2 {
                    t = String(t.dropFirst().dropLast()).trimmed; again = true
                } else if fq && "“«\"".unicodeScalars.contains(f) {
                    t = String(t.dropFirst()).trimmed; again = true
                } else if lq && "”»\"".unicodeScalars.contains(l) {
                    t = String(t.dropLast()).trimmed; again = true
                }
            }
        }
        return t.replacingRegex(#"\s{2,}"#, with: " ")
    }

    static func youTubeID(from text: String) -> String? {
        let t = text.trimmed
        if let id = t.regexGroup(#"[?&]v=([A-Za-z0-9_-]{11})"#, caseInsensitive: false) { return id }
        if let id = t.regexGroup(#"youtu\.be/([A-Za-z0-9_-]{11})"#, caseInsensitive: false) { return id }
        if let id = t.regexGroup(#"/(?:shorts|embed|live)/([A-Za-z0-9_-]{11})"#, caseInsensitive: false) { return id }
        if t.regexRange(#"^[A-Za-z0-9_-]{11}$"#, caseInsensitive: false) != nil { return t }
        return nil
    }

    /// One line that parses back into this same song (used by "Edit as text").
    var asLine: String {
        var s = "\(artist) - "
        if let album, !album.isEmpty, song.trimmed.isEmpty {
            s += "\(album) - \(L("Album", "Álbum"))"
        } else if let album, !album.isEmpty {
            s += "\(album) - \(L("Focus", "Foco")): \(song)"
        } else {
            s += song
        }
        if let manualURL, !manualURL.isEmpty { s += "  \(manualURL)" }
        return s
    }

    /// Same song? Used to keep download status when a list is edited as text.
    func sameSong(as other: SongItem) -> Bool {
        func k(_ s: String?) -> String { Matcher.compact(s ?? "") }
        return k(artist) == k(other.artist) && k(song) == k(other.song)
            && k(album) == k(other.album) && (manualURL ?? "") == (other.manualURL ?? "")
    }
}
