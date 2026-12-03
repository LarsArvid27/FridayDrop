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
let opts = DownloadOptions(ytdlp: yt, ffmpeg: Tools.find("ffmpeg"), maxHeight: 1080, preferH264: true, cookiesBrowser: "")
let songs = SongItem.parse("""
Slayyyter — “Wor$t man in America” — Álbum - foco: Nekromantik
Ozuna y De La Rose - Malas Decisiones
Carlos Vives y Juanes - Moster Inc. — Single
LISA — “Christmas Came Early This Year” — Single
Bad Bunny - DtMF
""")
let sem = DispatchSemaphore(value: 0)
Task {
    for s in songs {
        let r = await Downloader.search(artist: s.artist, song: s.song, opts: opts, jobID: UUID())
        switch r {
        case .failed(let e): print("✗ \(s.display): \(Downloader.friendlyError(e))")
        case .found(let clip, let alt, let up):
            print("• \(s.display)")
            print("    clip: \(clip.map { "\($0.candidate.title) [\($0.candidate.channel)] \($0.result.kind) \(String(format: "%.2f", $0.result.score))" } ?? "none")")
            print("    alt:  \(alt.map { "\($0.candidate.title) [\($0.candidate.channel)] \($0.result.kind)" } ?? "none")")
            if let up { print("    upcoming: \(up.candidate.title)") }
        }
    }
    sem.signal()
}
sem.wait()
