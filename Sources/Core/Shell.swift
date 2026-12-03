import Foundation

/// Keeps running processes per release day, so "Stop" can kill them.
final class ProcessRegistry {
    static let shared = ProcessRegistry()
    private let lock = NSLock()
    private var procs: [UUID: [Process]] = [:]

    func add(_ p: Process, for job: UUID) {
        lock.lock(); procs[job, default: []].append(p); lock.unlock()
    }

    func remove(_ p: Process, for job: UUID) {
        lock.lock(); procs[job]?.removeAll { $0 === p }; lock.unlock()
    }

    func terminate(job: UUID) {
        lock.lock(); let list = procs[job] ?? []; lock.unlock()
        for p in list where p.isRunning { p.terminate() }
    }

    func terminateAll() {
        lock.lock(); let all = procs.values.flatMap { $0 }; lock.unlock()
        for p in all where p.isRunning { p.terminate() }
    }
}

/// Splits incoming bytes into lines.
final class LineBuffer {
    private var pending = Data()

    func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let nl = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let lineData = pending.subdata(in: pending.startIndex..<nl)
            pending.removeSubrange(pending.startIndex...nl)
            if let s = String(data: lineData, encoding: .utf8), !s.isEmpty { lines.append(s) }
        }
        return lines
    }

    func flush() -> [String] {
        defer { pending = Data() }
        guard !pending.isEmpty, let s = String(data: pending, encoding: .utf8), !s.isEmpty else { return [] }
        return [s]
    }
}

final class OutputCollector {
    private let lock = NSLock()
    private let outBuf = LineBuffer()
    private let errBuf = LineBuffer()
    private(set) var out = ""
    private(set) var err = ""
    let onLine: ((String) -> Void)?

    init(onLine: ((String) -> Void)?) { self.onLine = onLine }

    func append(_ data: Data, isErr: Bool) {
        lock.lock()
        let lines = isErr ? errBuf.append(data) : outBuf.append(data)
        for l in lines { if isErr { err += l + "\n" } else { out += l + "\n" } }
        lock.unlock()
        for l in lines { onLine?(l) }
    }

    func finish() {
        lock.lock()
        let o = outBuf.flush(), e = errBuf.flush()
        for l in o { out += l + "\n" }
        for l in e { err += l + "\n" }
        lock.unlock()
        for l in o + e { onLine?(l) }
    }
}

struct RunResult {
    var status: Int32
    var stdout: String
    var stderr: String
    var killed: Bool
}

enum Shell {
    static func run(_ exe: String, _ args: [String], jobID: UUID? = nil,
                    environment: [String: String]? = nil,
                    onLine: ((String) -> Void)? = nil) async -> RunResult {
        await withCheckedContinuation { (cont: CheckedContinuation<RunResult, Never>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            if let environment { p.environment = environment }
            let outPipe = Pipe(), errPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe
            p.standardInput = FileHandle.nullDevice
            let collector = OutputCollector(onLine: onLine)
            outPipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if !d.isEmpty { collector.append(d, isErr: false) }
            }
            errPipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if !d.isEmpty { collector.append(d, isErr: true) }
            }
            p.terminationHandler = { proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let restOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                let restErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if !restOut.isEmpty { collector.append(restOut, isErr: false) }
                if !restErr.isEmpty { collector.append(restErr, isErr: true) }
                collector.finish()
                if let jobID { ProcessRegistry.shared.remove(proc, for: jobID) }
                let killed = proc.terminationReason == .uncaughtSignal
                cont.resume(returning: RunResult(status: proc.terminationStatus, stdout: collector.out,
                                                 stderr: collector.err, killed: killed))
            }
            do {
                try p.run()
                if let jobID { ProcessRegistry.shared.add(p, for: jobID) }
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(returning: RunResult(status: -1, stdout: "", stderr: error.localizedDescription, killed: false))
            }
        }
    }
}
