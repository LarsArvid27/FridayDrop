import Foundation

enum ItemStatus: String, Codable {
    case pending, searching, downloading, converting, done, notFound, waiting, failed

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ItemStatus(rawValue: raw) ?? .pending
    }

    /// Currently being worked on.
    var isActive: Bool { self == .searching || self == .downloading || self == .converting }
}

enum JobState: String, Codable {
    case draft, scheduled, running, retrying, finished

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = JobState(rawValue: raw) ?? .draft
    }
}

struct SongItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var artist: String
    var song: String
    /// Album / EP name when the line had "Focus: song".
    var album: String? = nil
    /// YouTube link chosen by hand (skips the automatic search).
    var manualURL: String? = nil

    var status: ItemStatus = .pending
    var progress: Double = 0
    var videoID: String? = nil
    var videoTitle: String? = nil
    var channel: String? = nil
    var uploadDate: String? = nil
    var filePath: String? = nil
    var message: String? = nil
    var matchNote: String? = nil
    /// A premiere is pending: we downloaded a visualizer/audio for now and keep looking.
    var hasTemporaryFile: Bool = false

    init(artist: String, song: String, album: String? = nil, manualURL: String? = nil) {
        self.artist = artist
        self.song = song
        self.album = album
        self.manualURL = manualURL
    }

    enum CodingKeys: String, CodingKey {
        case id, artist, song, album, manualURL, status, progress, videoID, videoTitle, channel,
             uploadDate, filePath, message, matchNote, hasTemporaryFile
    }

    /// Clears everything learned from a previous download, so the song is looked up again.
    mutating func resetResult() {
        status = .pending
        progress = 0
        videoID = nil
        videoTitle = nil
        channel = nil
        uploadDate = nil
        filePath = nil
        message = nil
        matchNote = nil
        hasTemporaryFile = false
    }

    /// Album without a focus track yet: we search for the album name.
    var needsFocus: Bool { song.trimmed.isEmpty && !(album ?? "").trimmed.isEmpty }

    /// What to look for on YouTube.
    var searchSong: String { needsFocus ? (album ?? "") : song }

    var display: String { "\(artist) - \(searchSong)" }

    var fileBaseName: String {
        let raw = "\(artist) - \(searchSong)"
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: bad).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = cleaned.hasPrefix(".") ? String(cleaned.dropFirst()) : cleaned
        return String(trimmed.prefix(180))
    }

    var videoURL: URL? {
        if let id = videoID { return URL(string: "https://www.youtube.com/watch?v=\(id)") }
        if let m = manualURL { return URL(string: m) }
        return nil
    }

    var thumbnailURL: URL? {
        let id = videoID ?? manualURL.flatMap { SongItem.youTubeID(from: $0) }
        guard let id else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }
}

extension SongItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        song = (try? c.decodeIfPresent(String.self, forKey: .song)) ?? ""
        album = try? c.decodeIfPresent(String.self, forKey: .album)
        manualURL = try? c.decodeIfPresent(String.self, forKey: .manualURL)
        status = (try? c.decodeIfPresent(ItemStatus.self, forKey: .status)) ?? .pending
        progress = (try? c.decodeIfPresent(Double.self, forKey: .progress)) ?? 0
        videoID = try? c.decodeIfPresent(String.self, forKey: .videoID)
        videoTitle = try? c.decodeIfPresent(String.self, forKey: .videoTitle)
        channel = try? c.decodeIfPresent(String.self, forKey: .channel)
        uploadDate = try? c.decodeIfPresent(String.self, forKey: .uploadDate)
        filePath = try? c.decodeIfPresent(String.self, forKey: .filePath)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        matchNote = try? c.decodeIfPresent(String.self, forKey: .matchNote)
        hasTemporaryFile = (try? c.decodeIfPresent(Bool.self, forKey: .hasTemporaryFile)) ?? false
        if album?.isEmpty == true { album = nil }
        if manualURL?.isEmpty == true { manualURL = nil }
    }
}

struct ReleaseJob: Identifiable, Codable {
    var id = UUID()
    var name: String
    var date: Date
    var folderPath: String? = nil
    var items: [SongItem] = []
    var state: JobState = .draft
    var attempts: Int = 0
    var nextRetry: Date? = nil
    var lastRun: Date? = nil

    init(name: String, date: Date, folderPath: String? = nil) {
        self.name = name
        self.date = date
        self.folderPath = folderPath
    }

    enum CodingKeys: String, CodingKey {
        case id, name, date, folderPath, items, state, attempts, nextRetry, lastRun
    }

    var doneCount: Int { items.filter { $0.status == .done }.count }
    /// Songs that scheduled retries try again: not out yet, not found, or failed.
    var missingCount: Int { items.filter { $0.status == .notFound || $0.status == .waiting || $0.status == .failed }.count }
    var pendingCount: Int { items.filter { $0.status == .pending }.count }
    var failedCount: Int { items.filter { $0.status == .failed }.count }
}

extension ReleaseJob {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Friday Drop"
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
        folderPath = try? c.decodeIfPresent(String.self, forKey: .folderPath)
        items = (try? c.decodeIfPresent([SongItem].self, forKey: .items)) ?? []
        state = (try? c.decodeIfPresent(JobState.self, forKey: .state)) ?? .draft
        attempts = (try? c.decodeIfPresent(Int.self, forKey: .attempts)) ?? 0
        nextRetry = try? c.decodeIfPresent(Date.self, forKey: .nextRetry)
        lastRun = try? c.decodeIfPresent(Date.self, forKey: .lastRun)
        if folderPath?.isEmpty == true { folderPath = nil }
    }
}

enum JobCoding {
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: n) }
            let s = try c.decode(String.self)
            let iso = ISO8601DateFormatter()
            if let d = iso.date(from: s) { return d }
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: s) { return d }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Bad date \(s)")
        }
        return d
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
