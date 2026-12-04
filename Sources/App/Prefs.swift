import Foundation

enum Prefs {
    static var d: UserDefaults { .standard }

    static var fallbackFolder: String {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Movies"
        return (movies as NSString).appendingPathComponent("Friday Drop")
    }

    static func register() {
        d.register(defaults: [
            "language": "system",
            "defaultFolder": fallbackFolder,
            "datedSubfolder": true,
            "maxHeight": 0,
            "preferH264": true,
            "defaultWeekday": 6,   // Friday (Sunday = 1)
            "defaultHour": 7,
            "defaultMinute": 30,
            "retryEnabled": true,
            "retryMinutes": 30,
            "maxAttempts": 12,
            "keepAwake": true,
            "concurrency": 2,
            "autoUpdate": true,
            "cookiesBrowser": ""
        ])
        // 1.1.4: best quality + H.264 conversion becomes the standard.
        if !d.bool(forKey: "migratedBestQuality") {
            d.set(0, forKey: "maxHeight")
            d.set(true, forKey: "preferH264")
            d.set(true, forKey: "migratedBestQuality")
        }
    }

    static var defaultFolder: String {
        let f = d.string(forKey: "defaultFolder") ?? ""
        return f.isEmpty ? fallbackFolder : (f as NSString).expandingTildeInPath
    }
    static var datedSubfolder: Bool { d.bool(forKey: "datedSubfolder") }
    static var maxHeight: Int { d.integer(forKey: "maxHeight") }
    static var preferH264: Bool { d.bool(forKey: "preferH264") }
    static var weekday: Int { max(1, min(7, d.integer(forKey: "defaultWeekday"))) }
    static var hour: Int { d.integer(forKey: "defaultHour") }
    static var minute: Int { d.integer(forKey: "defaultMinute") }
    static var retryEnabled: Bool { d.bool(forKey: "retryEnabled") }
    static var retryMinutes: Int { max(5, d.integer(forKey: "retryMinutes")) }
    static var maxAttempts: Int { max(1, d.integer(forKey: "maxAttempts")) }
    static var keepAwake: Bool { d.bool(forKey: "keepAwake") }
    static var concurrency: Int { max(1, min(4, d.integer(forKey: "concurrency"))) }
    static var autoUpdate: Bool { d.bool(forKey: "autoUpdate") }
    static var cookiesBrowser: String { d.string(forKey: "cookiesBrowser") ?? "" }
}

func prettyPath(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}

enum DateText {
    static func long(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return f.string(from: date)
    }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("HHmm")
        return f.string(from: date)
    }

    static func dayAndTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("EEEdMMMHHmm")
        return f.string(from: date)
    }

    static func folderName(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// "20251128" → "28 Nov 2025"
    static func upload(_ s: String) -> String {
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        p.dateFormat = "yyyyMMdd"
        guard let d = p.date(from: s) else { return s }
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("dMMMyyyy")
        return f.string(from: d)
    }

    static func uploadDate(_ s: String) -> Date? {
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        p.dateFormat = "yyyyMMdd"
        return p.date(from: s)
    }
}
