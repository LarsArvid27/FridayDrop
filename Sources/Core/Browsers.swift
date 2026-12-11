import Foundation

/// Browsers yt-dlp can borrow YouTube cookies from (only used if YouTube asks for a sign-in check).
enum Browsers {
    static let all: [(id: String, name: String)] = [
        ("safari", "Safari"), ("chrome", "Chrome"), ("firefox", "Firefox"), ("zen", "Zen"),
        ("brave", "Brave"), ("edge", "Edge"),
    ]

    static func name(_ id: String) -> String { all.first { $0.id == id }?.name ?? id }

    /// Where the browser keeps its profile (nil for Safari, which is always there).
    static func dataPath(_ id: String) -> String? {
        let base = NSHomeDirectory() + "/Library/Application Support/"
        switch id {
        case "chrome": return base + "Google/Chrome"
        case "firefox": return base + "Firefox"
        case "zen": return base + "zen"
        case "brave": return base + "BraveSoftware/Brave-Browser"
        case "edge": return base + "Microsoft Edge"
        default: return nil
        }
    }

    static func isInstalled(_ id: String) -> Bool {
        if id.isEmpty { return false }
        guard let p = dataPath(id) else { return true }
        return FileManager.default.fileExists(atPath: p)
    }

    /// Value for --cookies-from-browser, or nil when not set or the browser isn't on this Mac.
    static func argument(for id: String) -> String? {
        guard isInstalled(id) else { return nil }
        // Zen is built on Firefox: point yt-dlp at Zen's profile folder.
        if id == "zen", let p = dataPath(id) { return "firefox:" + p }
        return id
    }

    static func isCookieError(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("cookies database") || t.contains("cookie database")
            || (t.contains("cookie") && (t.contains("could not") || t.contains("failed to") || t.contains("permission")))
    }
}
