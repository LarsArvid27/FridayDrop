import Foundation

struct DownloadOptions {
    var ytdlp: String
    var ffmpeg: String?
    var maxHeight: Int        // 0 = best available (4K when there is)
    var convertH264: Bool     // convert to H.264 MP4 for Premiere / After Effects
    var cookiesBrowser: String // "" = none

    /// Highest resolution first; at the same resolution prefer H.264/AAC so no conversion is needed.
    var formatArgs: [String] {
        let res = maxHeight > 0 ? "res:\(maxHeight)" : "res"
        let sort = convertH264 ? "\(res),vcodec:h264,acodec:aac" : res
        return ["-f", "bv*+ba/b", "-S", sort, "--merge-output-format", "mp4/mkv"]
    }

    var commonArgs: [String] {
        var a = ["--no-colors", "--ignore-config", "--no-warnings"]
        if let c = Browsers.argument(for: cookiesBrowser) { a += ["--cookies-from-browser", c] }
        return a
    }

    var usesCookies: Bool { Browsers.argument(for: cookiesBrowser) != nil }

    var withoutCookies: DownloadOptions {
        var o = self
        o.cookiesBrowser = ""
        return o
    }
}

struct VideoMeta {
    var uploadDate: String?
    var title: String?
    var channel: String?
    var id: String?
    var vcodec: String? = nil
    var acodec: String? = nil
    var height: Int? = nil
    var duration: Double? = nil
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
        if r.status != 0 && opts.usesCookies && Browsers.isCookieError(r.stderr) {
            // The browser's cookies can't be read: search without them.
            return await runSearch(query, count: count, opts: opts.withoutCookies, jobID: jobID)
        }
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

    /// Upload date (yyyyMMdd) of one video, or nil if YouTube doesn't say.
    static func uploadDate(_ id: String, opts: DownloadOptions, jobID: UUID) async -> String? {
        let args = opts.commonArgs + ["--skip-download", "--no-playlist", "--print", "%(upload_date)s",
                                      "https://www.youtube.com/watch?v=\(id)"]
        let r = await Shell.run(opts.ytdlp, args, jobID: jobID, environment: Tools.environment)
        if r.status != 0 && opts.usesCookies && Browsers.isCookieError(r.stderr) {
            return await uploadDate(id, opts: opts.withoutCookies, jobID: jobID)
        }
        let d = r.stdout.trimmed
        return d.count == 8 && Int(d) != nil ? d : nil
    }

    static func date(_ yyyymmdd: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f.date(from: yyyymmdd)
    }

    /// Best videoclip that passes the check: an upload not on the artist's channel
    /// must not be older than `notBefore` (an old fan upload is never the new release).
    static func verifiedClip(_ candidates: [Candidate], artist: String, song: String, excluded: inout Set<String>,
                             dates: inout [String: String], notBefore: Date?, opts: DownloadOptions, jobID: UUID) async -> Matcher.Pick? {
        for _ in 0..<6 {
            guard let clip = Matcher.choose(candidates, artist: artist, song: song, excluding: excluded).clip else { return nil }
            let needsCheck = !clip.result.ownChannel
            guard needsCheck, let notBefore else { return clip }
            let id = clip.candidate.id
            if dates[id] == nil, let d = await uploadDate(id, opts: opts, jobID: jobID) { dates[id] = d }
            if let d = dates[id], let uploaded = date(d) {
                if uploaded >= notBefore { return clip }
            } else {
                return clip   // can't tell; keep it (it's still marked as not the artist's channel)
            }
            excluded.insert(id)
        }
        return nil
    }

    /// Searches YouTube for the song and picks the videoclip (and a stand-in if there isn't one).
    static func search(artist: String, song: String, opts: DownloadOptions, jobID: UUID,
                       excluding: Set<String> = [], notBefore: Date? = nil) async -> SearchResult {
        let pa = Matcher.primaryArtist(artist)
        let core = Matcher.coreSong(song)
        let allArtists = artist.replacingRegex(#"\s*(,|&|\+|\bx\b|\by\b|\band\b|\bwith\b|\bcon\b|\bft\.?|\bfeat\.?|\bfeaturing\b|\bvs\.?)\s*"#, with: " ")
        var all: [Candidate] = []
        var lastError: String? = nil
        var excluded = excluding
        var dates: [String: String] = [:]

        let queries = ["\(pa) \(core)", "\(pa) \(core) official video", "\(artist) \(song)", "\(allArtists) video oficial"]
        for q in queries {
            let (found, err) = await runSearch(q, count: 12, opts: opts, jobID: jobID)
            if err == "cancelled" { return .failed("cancelled") }
            if let err { lastError = err }
            for c in found where !all.contains(where: { $0.id == c.id }) {
                var c2 = c
                c2.index = all.count
                all.append(c2)
            }
            let live = all.filter { !$0.upcoming }
            // Stop early only with a sure match: right name, artist's own channel.
            if let clip = Matcher.choose(live, artist: artist, song: song, excluding: excluded).clip,
               clip.result.ownChannel { break }
        }

        if all.isEmpty, let lastError { return .failed(lastError) }

        let available = all.filter { !$0.upcoming }
        let upcoming = all.filter { $0.upcoming }
        let clip = await verifiedClip(available, artist: artist, song: song, excluded: &excluded, dates: &dates,
                                      notBefore: notBefore, opts: opts, jobID: jobID)
        let alt = Matcher.choose(available, artist: artist, song: song, excluding: excluded).alternative
        let up = Matcher.choose(upcoming, artist: artist, song: song, excluding: excluding).clip
        // A "videoclip" from an unknown channel loses to the artist's own visualizer / lyric video / audio.
        if let c = clip, !c.result.ownChannel, let a = alt, a.result.ownChannel {
            return .found(clip: nil, alternative: alt, upcomingClip: up)
        }
        return .found(clip: clip, alternative: alt, upcomingClip: up)
    }

    static func download(url: String, folder: String, baseName: String, opts: DownloadOptions, jobID: UUID,
                         onProgress: @escaping (Double) -> Void,
                         onConverting: @escaping () -> Void = {}) async -> DownloadOutcome {
        // Download into a hidden work folder, then convert / move the result next to the others.
        let work = (folder as NSString).appendingPathComponent(".Friday Drop work")
        try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
        let template = (work as NSString).appendingPathComponent(Tools.templateSafe(baseName) + ".%(ext)s")
        var args = opts.commonArgs + [
            "--no-playlist", "--newline", "--no-part", "--force-overwrites"]
        args += opts.formatArgs
        args += [
            "-o", template,
            "--progress-template", "download:PROG\t%(progress._percent_str)s",
            "--print", "before_dl:META\t%(upload_date)s\t%(title)s\t%(channel,uploader)s\t%(id)s\t%(vcodec)s\t%(acodec)s\t%(height)s\t%(duration)s",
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
                                      id: p.count > 4 ? field(p[4]) : nil,
                                      vcodec: p.count > 5 ? field(p[5]) : nil,
                                      acodec: p.count > 6 ? field(p[6]) : nil,
                                      height: p.count > 7 ? field(p[7]).flatMap { Int($0) } : nil,
                                      duration: p.count > 8 ? field(p[8]).flatMap { Double($0) } : nil))
            } else if line.hasPrefix("FILE\t") {
                box.setFile(String(line.dropFirst(5)).trimmed)
            }
        }
        if r.killed { return .cancelled }
        let (m, f) = box.read()
        if r.status == 0 {
            guard let downloaded = f, FileManager.default.fileExists(atPath: downloaded) else {
                return .success(file: f, meta: m)
            }
            let ext = (downloaded as NSString).pathExtension
            defer { _ = rmdir(work) }   // only removes it when empty (other songs may still be downloading)
            if opts.convertH264, let ff = opts.ffmpeg,
               !Converter.isEditFriendly(vcodec: m.vcodec, acodec: m.acodec, path: downloaded) {
                onConverting()
                let final = (folder as NSString).appendingPathComponent(baseName + ".mp4")
                let err = await Converter.toH264(input: downloaded, output: final, ffmpeg: ff, height: m.height,
                                                 duration: m.duration, acodec: m.acodec, jobID: jobID, onProgress: onProgress)
                try? FileManager.default.removeItem(atPath: downloaded)
                if err == "cancelled" { return .cancelled }
                if let err { return .failed(err) }
                return .success(file: final, meta: m)
            }
            let final = (folder as NSString).appendingPathComponent(baseName + "." + ext)
            try? FileManager.default.removeItem(atPath: final)
            do { try FileManager.default.moveItem(atPath: downloaded, toPath: final) } catch { return .success(file: downloaded, meta: m) }
            return .success(file: final, meta: m)
        }
        if isUpcoming(r.stderr + r.stdout) { return .upcoming }
        if opts.usesCookies && Browsers.isCookieError(r.stderr) {
            // Can't read that browser's cookies: download without them.
            return await download(url: url, folder: folder, baseName: baseName, opts: opts.withoutCookies, jobID: jobID,
                                  onProgress: onProgress, onConverting: onConverting)
        }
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
