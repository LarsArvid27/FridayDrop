import Foundation

enum ToolError: LocalizedError {
    case http(Int, String)
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let what): return fmt(L("Download failed (HTTP %@) for %@", "Descarga fallida (HTTP %@) de %@"), String(code), what)
        case .missing(let what): return what + L(" not found in download", " no encontrado en la descarga")
        }
    }
}

enum Tools {
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        let dir = base.appendingPathComponent("FridayDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var binDir: URL {
        let dir = supportDir.appendingPathComponent("bin", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var searchPath: [String] {
        [binDir.path, "/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.deno/bin", "/usr/bin", "/bin"]
    }

    static func find(_ name: String) -> String? {
        for dir in searchPath {
            let p = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    static var ytdlp: String? { find("yt-dlp") }
    static var ffmpeg: String? { find("ffmpeg") }
    static var deno: String? { find("deno") }

    /// PATH that includes our tools folder and Homebrew, so yt-dlp finds Deno and ffmpeg.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath.joined(separator: ":")
        env["NO_COLOR"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        env["LC_ALL"] = "en_US.UTF-8"
        return env
    }

    static var missing: [String] {
        var m: [String] = []
        if ytdlp == nil { m.append("yt-dlp") }
        if ffmpeg == nil { m.append("ffmpeg") }
        if deno == nil { m.append("Deno") }
        return m
    }

    // MARK: Install

    static func fetch(_ url: URL) async throws -> URL {
        var req = URLRequest(url: url)
        req.timeoutInterval = 300
        let (tmp, response) = try await URLSession.shared.download(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ToolError.http(http.statusCode, url.lastPathComponent)
        }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    static func place(_ file: URL, as name: String) throws {
        let dest = binDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: file, to: dest)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        // Make sure macOS doesn't block it.
        _ = removexattr(dest.path, "com.apple.quarantine", 0)
    }

    static func installFromZip(_ url: URL, binary: String) async throws {
        let zip = try await fetch(url)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: out)
            try? FileManager.default.removeItem(at: zip)
        }
        let r = await Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        if r.status != 0 { throw ToolError.missing(binary) }
        // Find the binary anywhere inside.
        let en = FileManager.default.enumerator(at: out, includingPropertiesForKeys: nil)
        while let f = en?.nextObject() as? URL {
            if f.lastPathComponent == binary {
                try place(f, as: binary)
                return
            }
        }
        throw ToolError.missing(binary)
    }

    static func installYtDlp() async throws {
        let f = try await fetch(URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!)
        try place(f, as: "yt-dlp")
    }

    /// Tries several download sources until one gives a working ffmpeg (evermeet.cx stopped working in 2026).
    static func installFFmpeg() async throws {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "amd64"
        #endif
        let riedl = "https://ffmpeg.martin-riedl.de/redirect/latest/macos/\(arch)"
        let sources: [(ffmpeg: String, ffprobe: String)] = [
            ("\(riedl)/release/ffmpeg.zip", "\(riedl)/release/ffprobe.zip"),
            ("\(riedl)/snapshot/ffmpeg.zip", "\(riedl)/snapshot/ffprobe.zip"),
            ("https://evermeet.cx/ffmpeg/get/zip", "https://evermeet.cx/ffmpeg/get/ffprobe/zip"),
            ("https://evermeet.cx/ffmpeg/getrelease/zip", "https://evermeet.cx/ffmpeg/getrelease/ffprobe/zip"),
        ]
        var lastError: Error = ToolError.missing("ffmpeg")
        for src in sources {
            do {
                try await installFromZip(URL(string: src.ffmpeg)!, binary: "ffmpeg")
                let check = await Shell.run(binDir.appendingPathComponent("ffmpeg").path, ["-version"])
                guard check.status == 0 else { throw ToolError.missing("ffmpeg") }
                try? await installFromZip(URL(string: src.ffprobe)!, binary: "ffprobe")
                return
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static func installDeno() async throws {
        #if arch(arm64)
        let arch = "aarch64"
        #else
        let arch = "x86_64"
        #endif
        try await installFromZip(URL(string: "https://github.com/denoland/deno/releases/latest/download/deno-\(arch)-apple-darwin.zip")!, binary: "deno")
    }

    /// "%" in names would break yt-dlp's output template.
    static func templateSafe(_ s: String) -> String { s.replacingOccurrences(of: "%", with: "%%") }
}
