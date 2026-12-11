import Foundation
import AppKit
import UserNotifications
import ServiceManagement

@MainActor
final class JobStore: ObservableObject {
    static let shared = JobStore()

    @Published private(set) var jobs: [ReleaseJob] = []
    @Published private(set) var running: Set<UUID> = []
    @Published var installing = false
    @Published var installStatus = ""
    @Published private(set) var toolsReady = false
    @Published private(set) var ytdlpVersion: String? = nil

    private var queues: [UUID: [UUID]] = [:]
    private var stopRequested: Set<UUID> = []
    private var timer: Timer?
    private var awakeActivity: NSObjectProtocol?
    private var awakeActivityKeepsMacAwake = false
    private var alarm: DispatchSourceTimer?
    private var alarmDate: Date?
    private var saveWork: DispatchWorkItem?

    private var fileURL: URL { Tools.supportDir.appendingPathComponent("jobs.json") }

    init() {
        Prefs.register()
        load()
        refreshTools()
        let summary = jobs.map { "\($0.name) [\($0.state.rawValue) \(DateText.dayAndTime($0.date))]" }.joined(separator: ", ")
        SchedulerLog.write("App started. Release days: \(summary.isEmpty ? "none" : summary)")
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            SchedulerLog.write("Mac going to sleep")
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            SchedulerLog.write("Mac woke up")
            Task { @MainActor in
                self?.tick(reason: "wake")
                try? await Task.sleep(nanoseconds: 8_000_000_000) // let Wi-Fi come back, then check again
                self?.tick(reason: "wake +8s")
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.tick(reason: "screen on / unlocked") }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick(reason: "app opened") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.tick(reason: "launch") }
        updateKeepAwake()
    }

    // MARK: Reading

    func job(_ id: UUID) -> ReleaseJob? { jobs.first { $0.id == id } }
    private func index(_ id: UUID) -> Int? { jobs.firstIndex { $0.id == id } }
    func item(_ itemID: UUID, in jobID: UUID) -> SongItem? { job(jobID)?.items.first { $0.id == itemID } }

    var sortedJobs: [ReleaseJob] { jobs.sorted { $0.date > $1.date } }
    var isBusy: Bool { !running.isEmpty || installing }
    func isRunning(_ id: UUID) -> Bool { running.contains(id) }

    var nextScheduled: ReleaseJob? {
        jobs.filter { $0.state == .scheduled || $0.state == .retrying }
            .min { ($0.state == .retrying ? ($0.nextRetry ?? $0.date) : $0.date) < ($1.state == .retrying ? ($1.nextRetry ?? $1.date) : $1.date) }
    }

    func outputFolder(for job: ReleaseJob) -> String {
        if let f = job.folderPath, !f.isEmpty { return (f as NSString).expandingTildeInPath }
        let base = Prefs.defaultFolder
        return Prefs.datedSubfolder ? (base as NSString).appendingPathComponent(DateText.folderName(job.date)) : base
    }

    // MARK: Saving

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            var loaded = try JobCoding.decoder().decode([ReleaseJob].self, from: data)
            for j in loaded.indices {
                for k in loaded[j].items.indices where loaded[j].items[k].status.isActive {
                    loaded[j].items[k].status = .pending
                    loaded[j].items[k].progress = 0
                }
                // The app was closed in the middle of a run: start again when due.
                if loaded[j].state == .running { loaded[j].state = .scheduled }
            }
            jobs = loaded
        } catch {
            let backup = Tools.supportDir.appendingPathComponent("jobs-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
    }

    func saveSoon() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.saveNow() }
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        if let data = try? JobCoding.encoder().encode(jobs) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func write(_ id: UUID, save: Bool = true, _ change: (inout ReleaseJob) -> Void) {
        guard let i = index(id) else { return }
        change(&jobs[i])
        if save { saveSoon() }
    }

    private func mutateItem(_ jobID: UUID, _ itemID: UUID, save: Bool = true, _ change: (inout SongItem) -> Void) {
        guard let i = index(jobID), let k = jobs[i].items.firstIndex(where: { $0.id == itemID }) else { return }
        change(&jobs[i].items[k])
        if save { saveSoon() }
    }

    // MARK: Release days

    /// Next default weekday at the default time (today if it hasn't passed yet).
    func defaultDate(from now: Date = Date()) -> Date {
        let cal = Calendar.current
        var comps = DateComponents()
        comps.weekday = Prefs.weekday
        comps.hour = Prefs.hour
        comps.minute = Prefs.minute
        return cal.nextDate(after: now, matching: comps, matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
    }

    @discardableResult
    func newJob() -> UUID {
        let date = defaultDate()
        let job = ReleaseJob(name: fmt(L("Releases · %@", "Lanzamientos · %@"), DateText.long(date)), date: date)
        jobs.append(job)
        saveSoon()
        return job.id
    }

    func rename(_ id: UUID, to name: String) {
        guard let j = job(id), j.name != name else { return }
        write(id) { $0.name = name }
    }

    func setDate(_ id: UUID, _ date: Date) {
        guard let j = job(id), abs(j.date.timeIntervalSince(date)) >= 1 else { return }
        write(id) { job in
            job.date = date
            if job.state == .finished && date > Date() && job.doneCount < job.items.count { job.state = .scheduled }
        }
        updateKeepAwake()
    }

    func setFolder(_ id: UUID, _ path: String?) {
        guard let j = job(id), j.folderPath != path else { return }
        write(id) { $0.folderPath = path }
    }

    func delete(_ id: UUID) {
        if running.contains(id) { stop(id) }
        jobs.removeAll { $0.id == id }
        queues[id] = nil
        saveSoon()
        updateKeepAwake()
    }

    func schedule(_ id: UUID) {
        write(id) { $0.state = .scheduled; $0.attempts = 0; $0.nextRetry = nil }
        updateKeepAwake()
        if let j = job(id), j.date <= Date() { run(id) }
    }

    func unschedule(_ id: UUID) {
        write(id) { $0.state = .draft; $0.nextRetry = nil }
        updateKeepAwake()
    }

    func stop(_ id: UUID) {
        guard running.contains(id) else {
            write(id) { if $0.state == .retrying { $0.state = .finished; $0.nextRetry = nil } }
            updateKeepAwake()
            return
        }
        stopRequested.insert(id)
        queues[id] = []
        ProcessRegistry.shared.terminate(job: id)
    }

    // MARK: Songs (add / edit / remove — works in any state)

    func addItems(_ items: [SongItem], to id: UUID) {
        guard !items.isEmpty else { return }
        write(id) { $0.items.append(contentsOf: items) }
        startPending(id)
    }

    /// Changes a song. If what to download changed, it is looked up again.
    func updateItem(_ jobID: UUID, _ itemID: UUID, artist: String, song: String, album: String?, manualURL: String?) {
        guard let old = item(itemID, in: jobID), !old.status.isActive else { return }
        var new = old
        new.artist = artist.trimmed
        new.song = song.trimmed
        new.album = (album ?? "").trimmed.isEmpty ? nil : (album ?? "").trimmed
        new.manualURL = (manualURL ?? "").trimmed.isEmpty ? nil : (manualURL ?? "").trimmed
        let changed = !new.sameSong(as: old)
        mutateItem(jobID, itemID) { it in
            it.artist = new.artist
            it.song = new.song
            it.album = new.album
            it.manualURL = new.manualURL
            if changed { it.resetResult() }
        }
        if changed { startPending(jobID) }
    }

    /// Sets the focus track of several albums at once (from the "albums without a focus track" list).
    func setFocusTracks(_ jobID: UUID, _ focus: [UUID: String]) {
        for (itemID, track) in focus where !track.trimmed.isEmpty {
            guard let it = item(itemID, in: jobID) else { continue }
            updateItem(jobID, itemID, artist: it.artist, song: track, album: it.album, manualURL: it.manualURL)
        }
    }

    func removeItem(_ itemID: UUID, from jobID: UUID) {
        guard let it = item(itemID, in: jobID), !it.status.isActive else { return }
        write(jobID) { $0.items.removeAll { $0.id == itemID } }
        queues[jobID]?.removeAll { $0 == itemID }
    }

    /// "Edit as text": keeps the status of songs that didn't change.
    func replaceItems(_ jobID: UUID, with parsed: [SongItem]) {
        guard let j = job(jobID) else { return }
        var result: [SongItem] = []
        var pool = j.items
        for p in parsed {
            if let k = pool.firstIndex(where: { $0.sameSong(as: p) }) {
                result.append(pool.remove(at: k))
            } else {
                result.append(p)
            }
        }
        // Songs being downloaded right now can't be removed.
        let active = pool.filter { $0.status.isActive }
        result.append(contentsOf: active)
        let removed = Set(pool.filter { !$0.status.isActive }.map(\.id))
        write(jobID) { $0.items = result }
        queues[jobID]?.removeAll { removed.contains($0) }
        startPending(jobID)
    }

    func retryItem(_ itemID: UUID, in jobID: UUID) {
        guard let it = item(itemID, in: jobID), !it.status.isActive else { return }
        mutateItem(jobID, itemID) { $0.resetResult() }
        startPending(jobID, force: true)
    }

    func setManualURL(_ url: String?, item itemID: UUID, job jobID: UUID) {
        guard let it = item(itemID, in: jobID), !it.status.isActive else { return }
        let link: String? = (url ?? "").trimmed.isEmpty ? nil : (url ?? "").trimmed
        mutateItem(jobID, itemID) { $0.manualURL = link; $0.resetResult() }
        startPending(jobID, force: true)
    }

    /// New or changed songs: add to the running queue, or start them if the release day already ran.
    private func startPending(_ jobID: UUID, force: Bool = false) {
        guard let j = job(jobID) else { return }
        let pending = j.items.filter { $0.status == .pending }.map(\.id)
        guard !pending.isEmpty else { return }
        if running.contains(jobID) {
            var q = queues[jobID] ?? []
            for id in pending where !q.contains(id) { q.append(id) }
            queues[jobID] = q
            return
        }
        // Release days that already ran start the new songs right away.
        // Unscheduled / scheduled ones download them at their time (or with Download Now).
        let alreadyRan = j.state == .finished || j.state == .retrying
        if alreadyRan { run(jobID) }
    }

    // MARK: Running

    func tick(reason: String = "timer") {
        let now = Date()
        for j in jobs where !running.contains(j.id) {
            if j.state == .scheduled && j.date <= now {
                let late = Int(now.timeIntervalSince(j.date) / 60)
                SchedulerLog.write("Starting “\(j.name)” (\(reason))" + (late >= 2 ? ", \(late) min after its time" : ""))
                run(j.id)
            } else if j.state == .retrying, let next = j.nextRetry, next <= now {
                SchedulerLog.write("Retrying “\(j.name)” (\(reason)), try \(j.attempts + 1)")
                write(j.id) { $0.attempts += 1 }
                run(j.id)
            }
        }
        updateKeepAwake()
    }

    /// Exact alarm for the next scheduled time. It uses the wall clock, so it also fires right after the Mac wakes up.
    private func scheduleAlarm() {
        let next = jobs.compactMap { j -> Date? in
            if running.contains(j.id) { return nil }
            if j.state == .scheduled { return j.date }
            if j.state == .retrying { return j.nextRetry }
            return nil
        }.min()
        guard next != alarmDate else { return }
        alarm?.cancel()
        alarm = nil
        alarmDate = next
        guard let next else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        let seconds = max(0, next.timeIntervalSinceNow) + 1
        t.schedule(wallDeadline: .now() + seconds, leeway: .seconds(1))
        t.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.alarmDate = nil
                self?.tick(reason: "alarm")
            }
        }
        t.resume()
        alarm = t
        SchedulerLog.write("Next start set for \(DateText.dayAndTime(next))")
    }

    func run(_ id: UUID) {
        guard !running.contains(id), let j = job(id) else { return }
        guard let yt = Tools.ytdlp, toolsReady else {
            notify(L("Friday Drop couldn't start", "Friday Drop no ha podido empezar"),
                   L("The download tools aren't installed. Open the app and click Install Tools.",
                     "Las herramientas de descarga no están instaladas. Abre la app y pulsa Instalar herramientas."))
            return
        }
        let folder = outputFolder(for: j)
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        } catch {
            notify(L("Can't write to the download folder", "No se puede escribir en la carpeta de descargas"), prettyPath(folder))
            return
        }
        stopRequested.remove(id)
        running.insert(id)
        queues[id] = j.items.filter { $0.status != .done || $0.hasTemporaryFile }.map(\.id)
        write(id) { $0.state = .running; $0.lastRun = Date(); $0.nextRetry = nil }
        updateKeepAwake()

        let opts = DownloadOptions(ytdlp: yt, ffmpeg: Tools.ffmpeg, maxHeight: Prefs.maxHeight,
                                   convertH264: Prefs.preferH264, cookiesBrowser: Prefs.cookiesBrowser)
        let workers = Prefs.concurrency
        Task { @MainActor in
            await self.updateToolIfNeeded()
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<workers {
                    group.addTask { await self.worker(jobID: id, folder: folder, opts: opts) }
                }
            }
            self.finish(id)
        }
    }

    private func nextQueued(_ jobID: UUID) -> UUID? {
        guard var q = queues[jobID], !q.isEmpty else { return nil }
        let first = q.removeFirst()
        queues[jobID] = q
        return first
    }

    private func worker(jobID: UUID, folder: String, opts: DownloadOptions) async {
        while !stopRequested.contains(jobID), let itemID = nextQueued(jobID) {
            await process(itemID: itemID, jobID: jobID, folder: folder, opts: opts)
        }
    }

    private func convertingHandler(_ jobID: UUID, _ itemID: UUID) -> () -> Void {
        return { [weak self] in
            Task { @MainActor in
                self?.mutateItem(jobID, itemID, save: false) { $0.status = .converting; $0.progress = 0 }
            }
        }
    }

    private func progressHandler(_ jobID: UUID, _ itemID: UUID) -> (Double) -> Void {
        return { [weak self] value in
            Task { @MainActor in
                self?.mutateItem(jobID, itemID, save: false) { it in
                    if it.status == .downloading || it.status == .converting { it.progress = value }
                }
            }
        }
    }

    private func process(itemID: UUID, jobID: UUID, folder: String, opts: DownloadOptions) async {
        guard let item = self.item(itemID, in: jobID) else { return }
        if item.status == .done && !item.hasTemporaryFile { return }
        let jobDate = job(jobID)?.date ?? Date()
        let wasTemporary = item.hasTemporaryFile
        mutateItem(jobID, itemID, save: false) { $0.status = .searching; $0.progress = 0; $0.message = nil }

        // 1. A link chosen by hand.
        if let manual = item.manualURL, let vid = SongItem.youTubeID(from: manual) {
            mutateItem(jobID, itemID, save: false) { $0.status = .downloading }
            let outcome = await Downloader.download(url: "https://www.youtube.com/watch?v=\(vid)", folder: folder,
                                                    baseName: item.fileBaseName, opts: opts, jobID: jobID,
                                                    onProgress: progressHandler(jobID, itemID),
                                                onConverting: convertingHandler(jobID, itemID))
            apply(outcome, jobID: jobID, itemID: itemID, note: nil, temporary: false, checkAge: false, jobDate: jobDate)
            return
        }

        // 2. Search YouTube.
        let result = await Downloader.search(artist: item.artist, song: item.searchSong, opts: opts, jobID: jobID,
                                             notBefore: jobDate.addingTimeInterval(-21 * 86400))
        if stopRequested.contains(jobID) {
            mutateItem(jobID, itemID) { $0.status = wasTemporary ? .waiting : .pending }
            return
        }
        switch result {
        case .failed(let msg):
            if msg == "cancelled" {
                mutateItem(jobID, itemID) { $0.status = .pending }
            } else {
                mutateItem(jobID, itemID) { $0.status = .failed; $0.message = Downloader.friendlyError(msg) }
            }

        case .found(let clip, let alternative, let upcomingClip):
            if let clip {
                // Not on the artist's channel (often a fan re-upload before release day):
                // keep it for now, but keep looking for the official one while retries last.
                let provisional = !clip.result.ownChannel && Prefs.retryEnabled
                if provisional && wasTemporary && item.videoID == clip.candidate.id {
                    mutateItem(jobID, itemID) {
                        $0.status = .waiting
                        $0.message = L("Waiting for the video on the artist's channel", "Esperando el vídeo en el canal del artista")
                    }
                    return
                }
                let (notes, named) = matchNotes(clip, item: item, jobID: jobID, itemID: itemID)
                let note: String? = notes.isEmpty ? nil : notes.joined(separator: " · ")
                mutateItem(jobID, itemID, save: false) { $0.status = .downloading; $0.videoID = clip.candidate.id; $0.videoTitle = clip.candidate.title }
                let outcome = await Downloader.download(url: "https://www.youtube.com/watch?v=\(clip.candidate.id)", folder: folder,
                                                        baseName: named.fileBaseName, opts: opts, jobID: jobID,
                                                        onProgress: progressHandler(jobID, itemID),
                                                onConverting: convertingHandler(jobID, itemID))
                if case .upcoming = outcome {
                    await standIn(alternative, jobID: jobID, itemID: itemID, item: item, folder: folder, opts: opts,
                                  premiere: true, wasTemporary: wasTemporary, jobDate: jobDate)
                } else {
                    apply(outcome, jobID: jobID, itemID: itemID, note: note, temporary: provisional, checkAge: true, jobDate: jobDate)
                }
            } else if upcomingClip != nil {
                await standIn(alternative, jobID: jobID, itemID: itemID, item: item, folder: folder, opts: opts,
                              premiere: true, wasTemporary: wasTemporary, jobDate: jobDate)
            } else if alternative != nil {
                await standIn(alternative, jobID: jobID, itemID: itemID, item: item, folder: folder, opts: opts,
                              premiere: false, wasTemporary: wasTemporary, jobDate: jobDate)
            } else {
                mutateItem(jobID, itemID) {
                    $0.status = wasTemporary ? .waiting : .notFound
                    $0.message = L("No video found yet", "Aún no se ha encontrado ningún vídeo")
                }
            }
        }
    }

    /// Notes about the match, and the song renamed if the list had a typo.
    private func matchNotes(_ pick: Matcher.Pick, item: SongItem, jobID: UUID, itemID: UUID) -> ([String], SongItem) {
        var notes: [String] = []
        var named = item
        if pick.result.fuzzy && item.needsFocus {
            notes.append(fmt(L("Name didn't match exactly. Found “%@”, check it's the right one",
                               "El nombre no coincidía exactamente. Se encontró «%@», comprueba que es el correcto"), pick.candidate.title))
        }
        if pick.result.fuzzy && !item.needsFocus {
            if let fixed = Matcher.correctedName(song: item.song, title: pick.candidate.title), fixed != item.song {
                notes.append(fmt(L("Name corrected from “%@” to “%@” to match the video",
                                   "Nombre corregido de «%@» a «%@» según el vídeo"), item.song, fixed))
                named.song = fixed
                mutateItem(jobID, itemID) { $0.song = fixed }
            } else {
                notes.append(fmt(L("Name didn't match exactly. Found “%@”, check it's the right one",
                                   "El nombre no coincidía exactamente. Se encontró «%@», comprueba que es el correcto"), pick.candidate.title))
            }
        }
        if !pick.result.ownChannel && !pick.candidate.channel.isEmpty {
            notes.append(fmt(L("Uploaded by “%@”, not the artist's channel. Check it's official.",
                               "Subido por «%@», no es el canal del artista. Comprueba que es oficial."), pick.candidate.channel))
        }
        return (notes, named)
    }

    /// No videoclip yet: download the visualizer / audio version instead.
    private func standIn(_ alt: Matcher.Pick?, jobID: UUID, itemID: UUID, item: SongItem, folder: String,
                         opts: DownloadOptions, premiere: Bool, wasTemporary: Bool, jobDate: Date) async {
        let waitingMessage = L("Not public yet — will try again", "Aún no es público, se volverá a intentar")
        guard let alt else {
            mutateItem(jobID, itemID) {
                $0.status = premiere ? .waiting : .notFound
                $0.message = premiere ? waitingMessage : L("No official video found yet", "Aún no se ha encontrado el vídeo oficial")
            }
            return
        }
        if wasTemporary && premiere {
            // We already have the stand-in; keep waiting for the real one.
            mutateItem(jobID, itemID) { $0.status = .waiting; $0.message = waitingMessage }
            return
        }
        let kindLabel = alt.result.kind.label
        let (extraNotes, named) = matchNotes(alt, item: item, jobID: jobID, itemID: itemID)
        var note: String
        if premiere {
            note = fmt(L("The videoclip premieres later. Downloaded the %@ for now",
                         "El videoclip se estrena más tarde. De momento se ha descargado %@"), kindLabel)
        } else if alt.result.kind == .visualizer {
            note = L("No videoclip found. Downloaded the visualizer", "No hay videoclip. Se ha descargado el visualizer")
        } else if alt.result.kind == .lyric {
            note = L("No videoclip found. Downloaded the lyric video", "No hay videoclip. Se ha descargado el lyric video")
        } else {
            note = L("No videoclip found. Downloaded the audio version with the cover", "No hay videoclip. Se ha descargado la versión con la portada")
        }
        if !extraNotes.isEmpty { note += " · " + extraNotes.joined(separator: " · ") }
        mutateItem(jobID, itemID, save: false) { $0.status = .downloading; $0.videoID = alt.candidate.id; $0.videoTitle = alt.candidate.title }
        let outcome = await Downloader.download(url: "https://www.youtube.com/watch?v=\(alt.candidate.id)", folder: folder,
                                                baseName: named.fileBaseName, opts: opts, jobID: jobID,
                                                onProgress: progressHandler(jobID, itemID),
                                                onConverting: convertingHandler(jobID, itemID))
        apply(outcome, jobID: jobID, itemID: itemID, note: note, temporary: premiere, checkAge: true, jobDate: jobDate)
    }

    private func apply(_ outcome: DownloadOutcome, jobID: UUID, itemID: UUID, note: String?, temporary: Bool,
                       checkAge: Bool, jobDate: Date) {
        switch outcome {
        case .success(let file, let meta):
            // A temporary download (fan upload / stand-in) replaced by the real one: delete the old file.
            if let before = item(itemID, in: jobID), before.hasTemporaryFile, let old = before.filePath,
               let file, old != file {
                try? FileManager.default.removeItem(atPath: old)
            }
            var notes: [String] = []
            if let note { notes.append(note) }
            if checkAge, let up = meta.uploadDate, let d = DateText.uploadDate(up),
               d < jobDate.addingTimeInterval(-21 * 86400) {
                notes.append(fmt(L("Heads up: uploaded %@, so it may not be the new release",
                                   "Ojo: subido el %@, puede que no sea el nuevo lanzamiento"), DateText.upload(up)))
            }
            mutateItem(jobID, itemID) { it in
                it.status = temporary ? .waiting : .done
                it.progress = 1
                it.hasTemporaryFile = temporary
                it.message = temporary ? L("Not public yet — will try again", "Aún no es público, se volverá a intentar") : nil
                it.matchNote = notes.isEmpty ? nil : notes.joined(separator: " · ")
                if let id = meta.id { it.videoID = id }
                if let t = meta.title { it.videoTitle = t }
                it.channel = meta.channel
                it.uploadDate = meta.uploadDate
                if let file { it.filePath = file }
            }
        case .upcoming:
            mutateItem(jobID, itemID) {
                $0.status = .waiting
                $0.message = L("Not public yet — will try again", "Aún no es público, se volverá a intentar")
            }
        case .failed(let msg):
            mutateItem(jobID, itemID) { $0.status = .failed; $0.message = msg }
        case .cancelled:
            mutateItem(jobID, itemID) { $0.status = $0.hasTemporaryFile ? .waiting : .pending; $0.progress = 0 }
        }
    }

    private func finish(_ id: UUID) {
        running.remove(id)
        queues[id] = nil
        guard let j = job(id) else { updateKeepAwake(); return }

        if stopRequested.contains(id) {
            stopRequested.remove(id)
            write(id) { job in
                for k in job.items.indices where job.items[k].status.isActive {
                    job.items[k].status = .pending
                    job.items[k].progress = 0
                }
                job.state = .draft
                job.nextRetry = nil
            }
            updateKeepAwake()
            return
        }

        // Songs added at the very end of the run.
        if j.items.contains(where: { $0.status == .pending }) {
            run(id)
            return
        }

        let total = j.items.count
        let done = j.doneCount
        let missing = j.missingCount
        if missing > 0 && Prefs.retryEnabled && j.attempts < Prefs.maxAttempts {
            let next = Date().addingTimeInterval(Double(Prefs.retryMinutes * 60))
            write(id) { $0.state = .retrying; $0.nextRetry = next }
            if j.attempts == 0 {
                notify(fmt(L("%@ of %@ videos downloaded", "%@ de %@ vídeos descargados"), String(done), String(total)),
                       fmt(L("%@ not out yet. Trying again at %@.", "%@ aún no han salido. Se reintentará a las %@."),
                           String(missing), DateText.time(next)))
            }
        } else {
            write(id) { job in
                job.state = .finished
                job.nextRetry = nil
                // No more retries: what we downloaded for now is what we keep.
                for k in job.items.indices where job.items[k].hasTemporaryFile && job.items[k].filePath != nil {
                    job.items[k].status = .done
                    job.items[k].hasTemporaryFile = false
                    job.items[k].message = nil
                }
            }
            let finalDone = self.job(id)?.doneCount ?? done
            if finalDone == total {
                notify(fmt(L("All %@ videos downloaded ✓", "Los %@ vídeos descargados ✓"), String(total)), j.name)
            } else {
                notify(fmt(L("%@ of %@ videos downloaded", "%@ de %@ vídeos descargados"), String(finalDone), String(total)), j.name)
            }
        }
        saveNow()
        updateKeepAwake()
    }

    // MARK: Tools

    func refreshTools() {
        toolsReady = Tools.missing.isEmpty
        if let yt = Tools.ytdlp {
            Task { @MainActor in self.ytdlpVersion = await Downloader.version(yt) }
        } else {
            ytdlpVersion = nil
        }
    }

    func installTools(force: Bool = false) {
        guard !installing else { return }
        installing = true
        installStatus = L("Getting ready…", "Preparando…")
        Task { @MainActor in
            var errors: [String] = []
            if force || Tools.ytdlp == nil {
                installStatus = L("Downloading yt-dlp…", "Descargando yt-dlp…")
                do { try await Tools.installYtDlp() } catch { errors.append("yt-dlp (\(error.localizedDescription))") }
            }
            if force || Tools.deno == nil {
                installStatus = L("Downloading Deno (helps read YouTube)…", "Descargando Deno (ayuda a leer YouTube)…")
                do { try await Tools.installDeno() } catch { errors.append("Deno (\(error.localizedDescription))") }
            }
            if force || Tools.ffmpeg == nil {
                installStatus = L("Downloading ffmpeg…", "Descargando ffmpeg…")
                do { try await Tools.installFFmpeg() } catch { errors.append("ffmpeg (\(error.localizedDescription))") }
            }
            installing = false
            refreshTools()
            if errors.isEmpty && toolsReady {
                installStatus = ""
                UserDefaults.standard.set(Date(), forKey: "lastToolUpdate")
            } else {
                installStatus = fmt(L("Couldn't install: %@. Alternative: install Homebrew and run “brew install yt-dlp ffmpeg deno” in Terminal, then reopen the app.",
                                      "No se ha podido instalar: %@. Alternativa: instala Homebrew y ejecuta «brew install yt-dlp ffmpeg deno» en el Terminal, y vuelve a abrir la app."),
                                    errors.isEmpty ? Tools.missing.joined(separator: ", ") : errors.joined(separator: ", "))
            }
            tick()
        }
    }

    private func updateToolIfNeeded() async {
        guard Prefs.autoUpdate, let yt = Tools.ytdlp, yt.hasPrefix(Tools.binDir.path) else { return }
        let last = UserDefaults.standard.object(forKey: "lastToolUpdate") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 20 * 3600 else { return }
        UserDefaults.standard.set(Date(), forKey: "lastToolUpdate")
        await Downloader.update(yt)
        ytdlpVersion = await Downloader.version(yt)
    }

    // MARK: System

    /// While something is scheduled: no App Nap (macOS would slow down the app's clock in the background),
    /// and, if the setting is on, no idle sleep.
    func updateKeepAwake() {
        scheduleAlarm()
        let need = !running.isEmpty || jobs.contains { $0.state == .scheduled || $0.state == .retrying }
        let keepMacAwake = Prefs.keepAwake
        if let a = awakeActivity, !need || awakeActivityKeepsMacAwake != keepMacAwake {
            ProcessInfo.processInfo.endActivity(a)
            awakeActivity = nil
        }
        if need && awakeActivity == nil {
            var options: ProcessInfo.ActivityOptions = keepMacAwake ? [.userInitiated, .idleSystemSleepDisabled]
                                                                    : [.userInitiatedAllowingIdleSystemSleep]
            options.insert(.suddenTerminationDisabled)
            options.insert(.automaticTerminationDisabled)
            awakeActivity = ProcessInfo.processInfo.beginActivity(options: options, reason: "Friday Drop has scheduled downloads")
            awakeActivityKeepsMacAwake = keepMacAwake
        }
    }

    func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    /// Returns an error message, or nil if it worked.
    func setLaunchAtLogin(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return fmt(L("macOS said no: %@. You can add it by hand in System Settings → General → Login Items.",
                         "macOS no lo ha permitido: %@. Puedes añadirlo a mano en Ajustes del Sistema → General → Ítems de inicio."),
                       error.localizedDescription)
        }
    }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func shutdown() {
        ProcessRegistry.shared.terminateAll()
        saveNow()
    }
}
