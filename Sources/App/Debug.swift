import SwiftUI
import AppKit

/// Layout logging, only when the app is started with FRIDAYDROP_DEBUG=1 (used by CI).
enum DebugLayout {
    static let on = ProcessInfo.processInfo.environment["FRIDAYDROP_DEBUG"] == "1"

    static func log(_ s: String) {
        guard on else { return }
        FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
    }

    static func dumpWindows() {
        guard on else { return }
        for w in NSApp.windows {
            log("WINDOW '\(w.title)' frame=\(w.frame) content=\(w.contentView?.frame ?? .zero) layoutRect=\(w.contentLayoutRect) visible=\(w.isVisible)")
            if let v = w.contentView { dump(v, depth: 0) }
        }
    }

    private static func dump(_ v: NSView, depth: Int) {
        guard depth < 14 else { return }
        let f = v.convert(v.bounds, to: nil)
        log(String(repeating: "  ", count: depth) + "\(type(of: v)) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))\(v.isHidden ? " hidden" : "")")
        for s in v.subviews { dump(s, depth: depth + 1) }
    }
}

extension View {
    func debugFrame(_ name: String) -> some View {
        background(GeometryReader { g in
            Color.clear
                .onAppear { DebugLayout.log("FRAME \(name) \(g.frame(in: .global))") }
                .onChange(of: g.size) { _ in DebugLayout.log("FRAME \(name) \(g.frame(in: .global))") }
        })
    }
}
