import Foundation

struct DownloadOptions {
    var ytdlp: String
    var ffmpeg: String?
    var maxHeight: Int        // 0 = best available
    var preferH264: Bool
    var cookiesBrowser: String // "" = none

    var format: String {
        let h = maxHeight > 0 ? "[height<=\(maxHeight)]" : ""
        if preferH264 {
            return "bv*\(h)[vcodec^=avc1]+ba[ext=m4a]/bv*\(h)+ba/b\(h)/b"
        }
        return "bv*\(h)+ba/b\(h)/b"
    }

    var commonArgs: [String] {
        var a = ["--no-colors", "--ignore-config", "--no-warnings"]
        if !cookiesBrowser.isEmpty { a += ["--cookies-from-browser", cookiesBrowser] }
        return a
    }
}

struct VideoMeta {
    var uploadDate: String?
    var title: String?
    var channel: String?
    var id: String?
}

enum DownloadOutcome {
    case success(file: String?, meta: VideoMeta)
    case upcoming
    case failed(String)
    case cancelled
}

enum SearchResult {
    case found(clip: Matcher.Pick?, alternative: Matcher.Pick?, upcomingClip: Matcher.Pick?)
    case failed(String)
}

/// Thread-safe holder for what yt-dlp prints while downloading.
final class DownloadBox {
    private let lock = NSLock()
    private var meta = VideoMeta()
    private var file: String? = nil

    func setMeta(_ m: VideoMeta) { lock.lock(); meta = m; lock.unlock() }
    func setFile(_ f: String) { lock.lock(); file = f; lock.unlock() }
    func read() -> (VideoMeta, String?) { lock.lock(); defer { lock.unlock() }; return (meta, file) }
}

enum Downloader {
    static func field(_ s: Substring?) -> String? {
        guard let s else { return nil }
        let v = String(s).trimmed
        return (v.isEmpty || v == "NA" || v == "None") ? nil : v
    }

    static func runSearch(_ query: String, count: Int, opts: DownloadOptions, jobID: UUID) async -> ([Candidate], String?) {
        let args = opts.commonArgs + [
            "--flat-playlist", "--skip-download",
            "--print", "%(id)s\t%(title)s\t%(channel,uploader)s\t%(duration)s\t%(live_status)s",
            "ytsearch\(count):\(query)"
        ]
        let r = await Shell.run(opts.ytdlp, args, jobID: jobID, environment: Tools.environment)
        if r.killed { return ([], "cancelled") }
        var list: [Candidate] = []
        for (i, line) in r.stdout.split(separator: "\n").enumerated() {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2, let id = field(parts[0]), id.count == 11 else { continue }
            let title = field(parts[1]) ?? ""
            let channel = parts.count > 2 ? (field(parts[2]) ?? "") : ""
            let dur = parts.count > 3 ? field(parts[3]).flatMap { Double($0) } : nil
            let live = parts.count > 4 ? (field(parts[4]) ?? "") : ""
            list.append(Candidate(id: id, title: title, channel: channel, duration: dur,
                                  upcoming: live == "is_upcoming", index: i))
        }
        if list.isEmpty && r.status != 0 {
            return ([], r.stderr)
        }
        return (list, nil)
    }

    /// Searches YouTube for the song and picks the videoclip (and a stand-in if there isn't one).
    static func search(artist: String, song: String, opts: DownloadOptions, jobID: UUID, excluding: Set<String> = []) async -> SearchResult {
        let pa = Matcher.primaryArtist(artist)
        let core = Matcher.coreSong(song)
        var all: [Candidate] = []
        var lastError: String? = nil

        for q in ["\(pa) \(core)", "\(pa) \(core) official video", "\(artist) \(song)"] {
            let (found, err) = await runSearch(q, count: 12, opts: opts, jobID: jobID)
            if err == "cancelled" { return .failed("cancelled") }
            if let err { lastError = err }
            for c in found where !all.contains(where: { $0.id == c.id }) {
                var c2 = c
                c2.index = all.count
                all.append(c2)
            }
            let live = all.filter { !$0.upcoming }
            let pick = Matcher.choose(live, artist: artist, song: song, excluding: excluding)
            if pick.clip != nil { break }
        }

        if all.isEmpty, let lastError { return .failed(lastError) }

        let available = all.filter { !$0.upcoming }
        let upcoming = all.filter { $0.upcoming }
        let pick = Matcher.choose(available, artist: artist, song: song, excluding: excluding)
        let up = Matcher.choose(upcoming, artist: artist, song: song, excluding: excluding).clip
        return .found(clip: pick.clip, alternative: pick.alternative, upcomingClip: up)
    }

    static func download(url: String, folder: String, baseName: String, opts: DownloadOptions, jobID: UUID,
                         onProgress: @escaping (Double) -> Void) async -> DownloadOutcome {
        let template = (folder as NSString).appendingPathComponent(Tools.templateSafe(baseName) + ".%(ext)s")
        var args = opts.commonArgs + [
            "--no-playlist", "--newline", "--no-part", "--force-overwrites",
            "-f", opts.format,
            "--merge-output-format", "mp4",
            "-o", template,
            "--progress-template", "download:PROG\t%(progress._percent_str)s",
            "--print", "before_dl:META\t%(upload_date)s\t%(title)s\t%(channel,uploader)s\t%(id)s",
            "--print", "after_move:FILE\t%(filepath)s",
            "--no-simulate"
        ]
        if let ff = opts.ffmpeg { args += ["--ffmpeg-location", ff] }
        args.append(url)

        let box = DownloadBox()
        let r = await Shell.run(opts.ytdlp, args, jobID: jobID, environment: Tools.environment) { line in
            if line.hasPrefix("PROG\t") {
                let pct = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " %"))
                if let v = Double(pct) { onProgress(min(1, max(0, v / 100))) }
            } else if line.hasPrefix("META\t") {
                let p = line.split(separator: "\t", omittingEmptySubsequences: false)
                box.setMeta(VideoMeta(uploadDate: p.count > 1 ? field(p[1]) : nil,
                                      title: p.count > 2 ? field(p[2]) : nil,
                                      channel: p.count > 3 ? field(p[3]) : nil,
                                      id: p.count > 4 ? field(p[4]) : nil))
            } else if line.hasPrefix("FILE\t") {
                box.setFile(String(line.dropFirst(5)).trimmed)
            }
        }
        if r.killed { return .cancelled }
        let (m, f) = box.read()
        if r.status == 0 { return .success(file: f, meta: m) }
        if isUpcoming(r.stderr + r.stdout) { return .upcoming }
        return .failed(friendlyError(r.stderr.isEmpty ? r.stdout : r.stderr))
    }

    static func isUpcoming(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("will begin in") || t.contains("premieres in") || t.contains("is_upcoming")
            || t.contains("not available yet") || t.contains("this live event will begin")
            || t.contains("premiere will begin")
    }

    static func friendlyError(_ raw: String) -> String {
        let t = raw.lowercased()
        if t.contains("sign in to confirm") || t.contains("not a bot") {
            return L("YouTube asked for a sign-in check. In Settings, turn on “Use cookies from” your browser.",
                     "YouTube ha pedido una verificación de inicio de sesión. En Ajustes, activa «Usar cookies de» con tu navegador.")
        }
        if t.contains("ffmpeg") && (t.contains("not found") || t.contains("not installed")) {
            return L("ffmpeg is missing. Open Settings → Tools and click Install.", "Falta ffmpeg. Abre Ajustes → Herramientas y pulsa Instalar.")
        }
        if t.contains("requested format is not available") {
            return L("YouTube didn't offer a usable format. Try again later or update the tools in Settings.",
                     "YouTube no ha ofrecido un formato válido. Inténtalo más tarde o actualiza las herramientas en Ajustes.")
        }
        if t.contains("permission denied") || t.contains("read-only file system") {
            return L("Can't write to the download folder", "No se puede escribir en la carpeta de descargas")
        }
        let lines = raw.split(separator: "\n").map { String($0) }
        let err = lines.last(where: { $0.contains("ERROR") }) ?? lines.last ?? L("Unknown error", "Error desconocido")
        return err.replacingOccurrences(of: "ERROR: ", with: "").replacingRegex(#"^\[[^\]]+\]\s*[A-Za-z0-9_-]{11}:\s*"#, with: "")
    }

    static func version(_ ytdlp: String) async -> String? {
        let r = await Shell.run(ytdlp, ["--version"], environment: Tools.environment)
        let v = r.stdout.trimmed
        return r.status == 0 && !v.isEmpty ? v : nil
    }

    /// yt-dlp updates itself (works for the standalone binary we install).
    static func update(_ ytdlp: String) async {
        _ = await Shell.run(ytdlp, ["-U"], environment: Tools.environment)
    }
}
