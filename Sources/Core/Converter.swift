import Foundation

/// Turns any download (VP9 / AV1, 4K…) into an H.264 + AAC MP4 that Premiere and After Effects open smoothly.
enum Converter {
    /// Bitrate in kbit/s, high enough for editing.
    static func bitrate(height: Int?) -> Int {
        let h = height ?? 1080
        if h >= 2000 { return 50_000 }
        if h >= 1400 { return 30_000 }
        if h >= 1000 { return 16_000 }
        if h >= 700 { return 10_000 }
        return 6_000
    }

    /// Already editing-friendly? (H.264 video, AAC audio, MP4 file)
    static func isEditFriendly(vcodec: String?, acodec: String?, path: String) -> Bool {
        let v = (vcodec ?? "").lowercased()
        let a = (acodec ?? "").lowercased()
        let ext = (path as NSString).pathExtension.lowercased()
        let audioOK = a.hasPrefix("mp4a") || a.hasPrefix("aac") || a == "none" || a.isEmpty
        return (v.hasPrefix("avc") || v.hasPrefix("h264")) && audioOK && (ext == "mp4" || ext == "m4v")
    }

    /// Returns nil when it worked, "cancelled" if stopped, or an error message.
    static func toH264(input: String, output: String, ffmpeg: String, height: Int?, duration: Double?, acodec: String?,
                       jobID: UUID, onProgress: @escaping (Double) -> Void) async -> String? {
        let kb = bitrate(height: height)
        let tmp = (output as NSString).deletingPathExtension + ".converting.mp4"
        let a = (acodec ?? "").lowercased()
        let audio: [String] = (a.hasPrefix("mp4a") || a.hasPrefix("aac")) ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "320k"]
        let encoders: [[String]] = [
            // Apple's built-in encoder: fast, uses the Mac's media engine.
            ["-c:v", "h264_videotoolbox", "-b:v", "\(kb)k", "-maxrate", "\(kb * 3 / 2)k", "-bufsize", "\(kb * 2)k",
             "-profile:v", "high", "-allow_sw", "1"],
            // Fallback: software x264, best quality, slower.
            ["-c:v", "libx264", "-preset", "medium", "-crf", "16", "-profile:v", "high"],
        ]
        var lastError = "ffmpeg failed"
        for enc in encoders {
            var args = ["-y", "-hide_banner", "-nostats", "-loglevel", "error", "-progress", "pipe:1",
                        "-i", input, "-map", "0:v:0", "-map", "0:a:0?"]
            args += enc
            args += ["-pix_fmt", "yuv420p", "-tag:v", "avc1"]
            args += audio
            args += ["-movflags", "+faststart", tmp]
            let r = await Shell.run(ffmpeg, args, jobID: jobID, environment: Tools.environment) { line in
                guard let duration, duration > 0 else { return }
                if line.hasPrefix("out_time_us=") || line.hasPrefix("out_time_ms=") {
                    if let us = Double(line.split(separator: "=").last ?? "") {
                        onProgress(min(1, max(0, us / 1_000_000 / duration)))
                    }
                }
            }
            if r.killed {
                try? FileManager.default.removeItem(atPath: tmp)
                return "cancelled"
            }
            if r.status == 0 {
                try? FileManager.default.removeItem(atPath: output)
                do {
                    try FileManager.default.moveItem(atPath: tmp, toPath: output)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            lastError = r.stderr.split(separator: "\n").last.map(String.init) ?? lastError
            try? FileManager.default.removeItem(atPath: tmp)
        }
        return L("Couldn't convert to H.264: ", "No se ha podido convertir a H.264: ") + lastError
    }
}
