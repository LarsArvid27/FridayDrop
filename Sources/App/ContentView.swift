import SwiftUI
import AppKit

enum Brand {
    static let pink = Color(red: 0.93, green: 0.36, blue: 0.47)
    static let purple = Color(red: 0.60, green: 0.30, blue: 0.85)
    static let gradient = LinearGradient(colors: [pink, purple], startPoint: .leading, endPoint: .trailing)
}

struct ContentView: View {
    @EnvironmentObject var store: JobStore
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section(L("Release days", "Días de lanzamiento")) {
                    ForEach(store.sortedJobs) { job in
                        JobRow(job: job, running: store.isRunning(job.id))
                            .tag(job.id)
                            .contextMenu {
                                Button(L("Delete", "Eliminar"), role: .destructive) {
                                    if selection == job.id { selection = nil }
                                    store.delete(job.id)
                                }
                            }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minHeight: 0, maxHeight: .infinity)
            .debugFrame("sidebar")
            .navigationSplitViewColumnWidth(min: 230, ideal: 260)
            .toolbar {
                ToolbarItem {
                    Button {
                        selection = store.newJob()
                    } label: {
                        Label(L("New Release Day", "Nuevo día de lanzamiento"), systemImage: "plus")
                    }
                    .help(L("New Release Day", "Nuevo día de lanzamiento"))
                }
            }
        } detail: {
            VStack(spacing: 0) {
                if !store.toolsReady {
                    SetupCard()
                        .fixedSize(horizontal: false, vertical: true)
                        .debugFrame("setup")
                        .padding([.horizontal, .top], 16)
                }
                if let id = selection, store.job(id) != nil {
                    JobDetailView(jobID: id)
                        .id(id)
                } else {
                    WelcomeView {
                        selection = store.newJob()
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .debugFrame("detail")
        }
        .debugFrame("split")
        .onAppear {
            if selection == nil {
                selection = store.nextScheduled?.id ?? store.sortedJobs.first?.id
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .newReleaseDay)) { _ in
            selection = store.newJob()
        }
    }
}

struct JobRow: View {
    let job: ReleaseJob
    let running: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(job.name.isEmpty ? L("Untitled", "Sin título") : job.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(DateText.dayAndTime(job.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                StatePill(state: job.state, running: running, compact: true)
                if !job.items.isEmpty {
                    Text("\(job.doneCount)/\(job.items.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

struct StatePill: View {
    let state: JobState
    let running: Bool
    var compact: Bool = false

    private var info: (String, String, Color) {
        if running { return (L("Downloading", "Descargando"), "arrow.down.circle.fill", .blue) }
        switch state {
        case .draft: return (L("Not scheduled", "Sin programar"), "pencil", .secondary)
        case .scheduled: return (L("Scheduled", "Programado"), "clock.fill", Brand.purple)
        case .running: return (L("Starting…", "Empezando…"), "arrow.down.circle", .blue)
        case .retrying: return (L("Waiting to retry", "Esperando para reintentar"), "arrow.clockwise", .orange)
        case .finished: return (L("Finished", "Terminado"), "checkmark.circle.fill", .green)
        }
    }

    var body: some View {
        let (text, icon, color) = info
        if compact {
            Image(systemName: icon)
                .foregroundStyle(color)
                .help(text)
        } else {
            Label(text, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.12)))
        }
    }
}

struct WelcomeView: View {
    let onCreate: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Friday Drop")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(Brand.gradient)
            Text(L("Paste this week's releases, pick a time,\nand the music videos download on their own.",
                   "Pega los lanzamientos de la semana, elige una hora\ny los videoclips se descargan solos."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(action: onCreate) {
                Label(L("New Release Day", "Nuevo día de lanzamiento"), systemImage: "plus")
                    .padding(.horizontal, 8)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(Brand.purple)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SetupCard: View {
    @EnvironmentObject var store: JobStore

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 22))
                .foregroundStyle(Brand.purple)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("One-time setup", "Configuración inicial"))
                    .font(.headline)
                Text(L("Friday Drop needs three free helper tools (yt-dlp, ffmpeg and Deno) to download videos.",
                       "Friday Drop necesita tres herramientas gratuitas (yt-dlp, ffmpeg y Deno) para descargar vídeos."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.installing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(store.installStatus).font(.callout)
                    }
                    Text(L("One-time setup, about a minute. Keep the internet on.",
                           "Configuración inicial, cerca de un minuto. Mantén la conexión a internet."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !store.installStatus.isEmpty {
                    Text(L("Setup didn't finish", "La configuración no ha terminado"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(store.installStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button(L("Install Tools", "Instalar herramientas")) { store.installTools() }
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
                .disabled(store.installing)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Brand.purple.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.purple.opacity(0.25)))
    }
}
