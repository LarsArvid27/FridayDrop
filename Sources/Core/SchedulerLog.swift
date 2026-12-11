import Foundation

/// A small text log of what the scheduler did (launch, sleep/wake, starts), so a missed run can be explained.
/// Saved in ~/Library/Application Support/FridayDrop/scheduler.log
enum SchedulerLog {
    static var url: URL { Tools.supportDir.appendingPathComponent("scheduler.log") }
    private static let queue = DispatchQueue(label: "FridayDrop.SchedulerLog")

    static func write(_ message: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(f.string(from: Date()))  \(message)\n"
        queue.async {
            let path = url.path
            // Keep it small: start over past ~300 KB.
            if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size > 300_000 {
                try? FileManager.default.removeItem(atPath: path)
            }
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
