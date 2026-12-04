import Foundation

// Live check (CI only, not required to pass): searches YouTube for real songs and prints the pick.
UserDefaults.standard.set("english", forKey: "language")
let setup = DispatchSemaphore(value: 0)
Task {
    do { try await Tools.installFFmpeg(); print("ffmpeg install: OK") } catch { print("ffmpeg install FAILED: \(error.localizedDescription)") }
    do { try await Tools.installDeno(); print("deno install: OK") } catch { print("deno install FAILED: \(error.localizedDescription)") }
    do { try await Tools.installYtDlp(); print("yt-dlp install: OK") } catch { print("yt-dlp install FAILED: \(error.localizedDescription)") }
    if let ff = Tools.ffmpeg {
        let v = await Shell.run(ff, ["-version"])
        print("ffmpeg: \(ff) → \(v.stdout.split(separator: "\n").first ?? "?")")
    }
    print("missing: \(Tools.missing)")
    setup.signal()
}
setup.wait()
guard let yt = Tools.find("yt-dlp") else { print("no yt-dlp"); exit(0) }
let opts = DownloadOptions(ytdlp: yt, ffmpeg: Tools.find("ffmpeg"), maxHeight: 0, convertH264: true, cookiesBrowser: "")
let songs = SongItem.parse("""
Slayyyter — “Wor$t man in America” — Álbum - foco: Nekromantik
Ozuna y De La Rose - Malas Decisiones
Carlos Vives y Juanes - Moster Inc. — Single
LISA — “Christmas Came Early This Year” — Single
Bad Bunny - DtMF
Pink Floyd — “Dogs (Early version, Rough mix)” — Single
LISA — “Christmas Came Early This Year” — Single
Rocío Jurado — “Rocío Jurado en Directo” — Álbum - foco: ese hombre
""")
let sem = DispatchSemaphore(value: 0)
Task {
    for s in songs {
        let r = await Downloader.search(artist: s.artist, song: s.searchSong, opts: opts, jobID: UUID(),
                                        notBefore: Date().addingTimeInterval(-21 * 86400))
        switch r {
        case .failed(let e): print("✗ \(s.display): \(Downloader.friendlyError(e))")
        case .found(let clip, let alt, let up):
            print("• \(s.display)")
            print("    clip: \(clip.map { "\($0.candidate.title) [\($0.candidate.channel)] \($0.result.kind) \(String(format: "%.2f", $0.result.score)) id=\($0.candidate.id) own=\($0.result.ownChannel)" } ?? "none")")
            print("    alt:  \(alt.map { "\($0.candidate.title) [\($0.candidate.channel)] \($0.result.kind)" } ?? "none")")
            if let up { print("    upcoming: \(up.candidate.title)") }
        }
    }
    sem.signal()
}
sem.wait()

// What YouTube returns for the songs that weren't found, and why each result was taken or not.
let dbg = DispatchSemaphore(value: 0)
Task {
    for (artist, song) in [("LISA", "Christmas Came Early This Year"), ("Pink Floyd", "Dogs (Early version, Rough mix)")] {
        print("\n=== \(artist) - \(song)")
        for q in ["\(Matcher.primaryArtist(artist)) \(Matcher.coreSong(song))", "\(artist) \(song) official video"] {
            let (found, err) = await Downloader.runSearch(q, count: 12, opts: opts, jobID: UUID())
            print("  query: \(q)  \(err ?? "")")
            for c in found {
                let r = Matcher.evaluate(c, artist: artist, song: song)
                let verdict = r.map { "\($0.kind) \(String(format: "%.2f", $0.score)) own=\($0.ownChannel)" } ?? "rejected (kind \(Matcher.kind(of: c)), match \(Matcher.songMatch(song, in: c.title)))"
                print("   - \(c.title) [\(c.channel)] \(Int(c.duration ?? -1))s up=\(c.upcoming) → \(verdict)")
            }
        }
    }
    dbg.signal()
}
dbg.wait()

// H.264 conversion: a 4K VP9 test clip → H.264 MP4.
let conv = DispatchSemaphore(value: 0)
Task {
    guard let ff = Tools.find("ffmpeg") else { print("no ffmpeg"); conv.signal(); return }
    let dir = NSTemporaryDirectory()
    let src = dir + "test-vp9.webm", out = dir + "test-out.mp4"
    let g = await Shell.run(ff, ["-y", "-f", "lavfi", "-i", "testsrc2=size=3840x2160:rate=25:duration=4",
                                 "-f", "lavfi", "-i", "sine=duration=4", "-c:v", "libvpx-vp9", "-b:v", "2M", "-deadline", "realtime",
                                 "-c:a", "libopus", src])
    print("\nmake VP9 test clip: status \(g.status) \(g.stderr.suffix(200))")
    let t0 = Date()
    let err = await Converter.toH264(input: src, output: out, ffmpeg: ff, height: 2160, duration: 4, acodec: "opus",
                                     jobID: UUID()) { _ in }
    let info = await Shell.run(ff, ["-hide_banner", "-i", out])
    let lines = info.stderr.split(separator: "\n").filter { $0.contains("Stream") }
    print("convert: \(err ?? "OK") in \(Int(Date().timeIntervalSince(t0)))s")
    for l in lines { print("   \(l)") }
    conv.signal()
}
conv.wait()
