import SwiftUI
import AppKit

struct JobDetailView: View {
    @EnvironmentObject var store: JobStore
    let jobID: UUID

    @State private var showingAdd = false
    @State private var showingEditList = false
    @State private var showingMissingFocus = false
    @State private var editItem: SongItem? = nil
    @State private var linkItem: SongItem? = nil

    private var nameBinding: Binding<String> {
        Binding(get: { store.job(jobID)?.name ?? "" }, set: { store.rename(jobID, to: $0) })
    }

    private var dateBinding: Binding<Date> {
        Binding(get: { store.job(jobID)?.date ?? Date() }, set: { store.setDate(jobID, $0) })
    }

    var body: some View {
        if let job = store.job(jobID) {
            VStack(spacing: 0) {
                header(job)
                    .fixedSize(horizontal: false, vertical: true)
                    .debugFrame("header")
                Divider()
                if job.items.isEmpty {
                    emptySongs
                        .frame(minHeight: 0, maxHeight: .infinity)
                } else {
                    songList(job)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .debugFrame("songs")
                    missingFocusBar(job)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        showingEditList = true
                    } label: {
                        Label(L("Edit List", "Editar lista"), systemImage: "list.bullet.rectangle")
                    }
                    .help(L("Edit the whole list as text", "Editar toda la lista como texto"))
                    .disabled(job.items.isEmpty)

                    Button {
                        showingAdd = true
                    } label: {
                        Label(L("Add Songs", "Añadir canciones"), systemImage: "text.badge.plus")
                    }
                    .help(L("Add songs", "Añadir canciones"))
                }
            }
            .onAppear {
                // CI only: open a sheet so it can be screenshotted.
                switch ProcessInfo.processInfo.environment["FRIDAYDROP_OPEN"] {
                case "edit": editItem = job.items.last
                case "add": showingAdd = true
                case "list": showingEditList = true
                case "focus": showingMissingFocus = true
                default: break
                }
            }
            .sheet(isPresented: $showingAdd) {
                LocalizedRoot {
                    AddSongsSheet { items in store.addItems(items, to: jobID) }
                }
            }
            .sheet(isPresented: $showingMissingFocus) {
                LocalizedRoot {
                    MissingFocusSheet(items: job.items.filter { $0.needsFocus }) { focus in
                        store.setFocusTracks(jobID, focus)
                    }
                }
            }
            .sheet(isPresented: $showingEditList) {
                LocalizedRoot {
                    EditListSheet(initial: job.items.map { $0.asLine }.joined(separator: "\n")) { items in
                        store.replaceItems(jobID, with: items)
                    }
                }
            }
            .sheet(item: $editItem) { it in
                LocalizedRoot {
                    EditSongSheet(item: it) { artist, song, album, link in
                        store.updateItem(jobID, it.id, artist: artist, song: song, album: album, manualURL: link)
                    }
                }
            }
            .sheet(item: $linkItem) { it in
                LocalizedRoot {
                    LinkSheet(item: it) { url in store.setManualURL(url, item: it.id, job: jobID) }
                }
            }
        } else {
            Color.clear
        }
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ job: ReleaseJob) -> some View {
        let running = store.isRunning(jobID)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                TextField(L("Name", "Nombre"), text: nameBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 24, weight: .bold))
                StatePill(state: job.state, running: running)
            }

            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("DOWNLOAD", "DESCARGA")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    DatePicker("", selection: dateBinding, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .disabled(running)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("SAVE TO", "GUARDAR EN")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill").foregroundStyle(Brand.purple)
                        Text(prettyPath(store.outputFolder(for: job)))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 300, alignment: .leading)
                        Button(L("Choose…", "Elegir…")) { chooseFolder(job) }
                            .controlSize(.small)
                            .disabled(running)
                    }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                statusLine(job, running: running)
                Spacer()
                actions(job, running: running)
            }
        }
        .padding(18)
    }

    @ViewBuilder
    private func statusLine(_ job: ReleaseJob, running: Bool) -> some View {
        let total = job.items.count
        if running {
            HStack(spacing: 8) {
                ProgressView(value: Double(job.doneCount), total: Double(max(1, total)))
                    .frame(width: 120)
                Text(fmt(L("%@ of %@ downloaded", "%@ de %@ descargados"), String(job.doneCount), String(total)))
                    .foregroundStyle(.secondary)
            }
        } else if total == 0 {
            Text(L("Add songs to get started", "Añade canciones para empezar")).foregroundStyle(.secondary)
        } else {
            switch job.state {
            case .draft:
                Text(L("Click Schedule to arm it", "Pulsa Programar para activarlo")).foregroundStyle(.secondary)
            case .scheduled:
                Text(L("Starts in", "Empieza en") + " " + relative(job.date)).foregroundStyle(.secondary)
            case .retrying:
                Text(fmt(L("%@ of %@ downloaded", "%@ de %@ descargados"), String(job.doneCount), String(total)) + " · "
                     + fmt(L("Next try at %@", "Próximo intento a las %@"), DateText.time(job.nextRetry ?? Date())))
                    .foregroundStyle(.secondary)
            case .running, .finished:
                if job.pendingCount > 0 {
                    Label(job.pendingCount == 1
                          ? L("1 song not downloaded yet", "1 canción sin descargar")
                          : fmt(L("%@ songs not downloaded yet", "%@ canciones sin descargar"), String(job.pendingCount)),
                          systemImage: "sparkles")
                        .foregroundStyle(Brand.purple)
                } else {
                    Text(fmt(L("%@ of %@ downloaded", "%@ de %@ descargados"), String(job.doneCount), String(total)))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func actions(_ job: ReleaseJob, running: Bool) -> some View {
        let hasSongs = !job.items.isEmpty
        let leftToDo = job.items.contains { $0.status != .done || $0.hasTemporaryFile }
        Button {
            NSWorkspace.shared.open(URL(fileURLWithPath: store.outputFolder(for: job)))
        } label: {
            Label(L("Show in Finder", "Mostrar en Finder"), systemImage: "folder")
        }
        .disabled(!FileManager.default.fileExists(atPath: store.outputFolder(for: job)))

        if running {
            Button(role: .destructive) { store.stop(jobID) } label: {
                Label(L("Stop", "Detener"), systemImage: "stop.fill")
            }
        } else {
            switch job.state {
            case .draft:
                Button(L("Download Now", "Descargar ahora")) { store.run(jobID) }
                    .disabled(!hasSongs || !store.toolsReady)
                Button {
                    store.schedule(jobID)
                } label: {
                    Label(L("Schedule", "Programar"), systemImage: "clock")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
                .disabled(!hasSongs)
            case .scheduled:
                Button(L("Download Now", "Descargar ahora")) { store.run(jobID) }
                    .disabled(!store.toolsReady)
                Button(L("Unschedule", "Desprogramar")) { store.unschedule(jobID) }
            case .retrying:
                Button(L("Stop Retrying", "Dejar de reintentar")) { store.stop(jobID) }
                Button(L("Try Now", "Intentar ahora")) { store.run(jobID) }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.purple)
            case .running, .finished:
                if leftToDo {
                    Button {
                        store.run(jobID)
                    } label: {
                        Label(job.pendingCount > 0 ? L("Download New Songs", "Descargar las nuevas") : L("Try Again", "Reintentar"),
                              systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.purple)
                    .disabled(!store.toolsReady)
                }
                Button(L("Schedule Again", "Programar de nuevo")) { store.schedule(jobID) }
                    .disabled(job.date <= Date())
            }
        }
    }

    private func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Lang.locale
        f.unitsStyle = .full
        let s = f.localizedString(for: date, relativeTo: Date())
        // "in 3 hours" → "3 hours" / "dentro de 3 horas" → "3 horas"
        return s.replacingOccurrences(of: "in ", with: "").replacingOccurrences(of: "dentro de ", with: "")
    }

    private func chooseFolder(_ job: ReleaseJob) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: store.outputFolder(for: job))
        panel.prompt = L("Choose", "Elegir")
        if panel.runModal() == .OK, let url = panel.url {
            store.setFolder(jobID, url.path)
        }
    }

    // MARK: Songs

    private var emptySongs: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "music.note.list")
                .font(.system(size: 40))
                .foregroundStyle(Brand.gradient)
            Text(L("No songs yet", "Aún no hay canciones")).font(.title3.weight(.semibold))
            Text(L("Paste a list like “Artist - Song”, one per line.\nYou can copy it straight from a spreadsheet.",
                   "Pega una lista tipo «Artista - Canción», una por línea.\nPuedes copiarla directamente de una hoja de cálculo."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                showingAdd = true
            } label: {
                Label(L("Add Songs", "Añadir canciones"), systemImage: "text.badge.plus")
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(Brand.purple)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Bar at the very bottom: albums that still have no focus track.
    @ViewBuilder
    private func missingFocusBar(_ job: ReleaseJob) -> some View {
        let count = job.items.filter { $0.needsFocus }.count
        if count > 0 {
            Divider()
            HStack {
                Button {
                    showingMissingFocus = true
                } label: {
                    Label(count == 1
                          ? L("1 album without a focus track", "1 álbum sin canción foco")
                          : fmt(L("%@ albums without a focus track", "%@ álbumes sin canción foco"), String(count)),
                          systemImage: "opticaldisc")
                }
                .buttonStyle(.bordered)
                .tint(Brand.purple)
                Spacer()
                Text(L("Until you add one, the album name is searched.", "Mientras no lo añadas, se busca el nombre del álbum."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
    }

    private func songList(_ job: ReleaseJob) -> some View {
        List {
            ForEach(job.items) { item in
                ItemRow(item: item, menu: AnyView(itemMenu(item, job: job)))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if !item.status.isActive { editItem = item }
                    }
                    .contextMenu { itemMenu(item, job: job) }
            }
            Button {
                showingAdd = true
            } label: {
                Label(L("Add songs", "Añadir canciones"), systemImage: "plus.circle.fill")
                    .foregroundStyle(Brand.purple)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 6)
        }
        .listStyle(.inset)
    }

    @ViewBuilder
    private func itemMenu(_ item: SongItem, job: ReleaseJob) -> some View {
        let busy = item.status.isActive
        Button {
            editItem = item
        } label: {
            Label(L("Edit…", "Editar…"), systemImage: "pencil")
        }
        .disabled(busy)

        Button {
            linkItem = item
        } label: {
            Label(L("Use a Specific Link…", "Usar un enlace concreto…"), systemImage: "link")
        }
        .disabled(busy)

        Button {
            store.retryItem(item.id, in: jobID)
        } label: {
            Label(item.status == .done ? L("Download Again", "Descargar de nuevo") : L("Try Again", "Reintentar"),
                  systemImage: "arrow.clockwise")
        }
        .disabled(busy || !store.toolsReady)

        Divider()

        if let url = item.videoURL {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                Label(L("Open on YouTube", "Abrir en YouTube"), systemImage: "play.rectangle")
            }
        }
        if let path = item.filePath, FileManager.default.fileExists(atPath: path) {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            } label: {
                Label(L("Show in Finder", "Mostrar en Finder"), systemImage: "folder")
            }
        }

        Divider()

        Button(role: .destructive) {
            store.removeItem(item.id, from: jobID)
        } label: {
            Label(L("Remove", "Quitar"), systemImage: "trash")
        }
        .disabled(busy)
    }
}

struct ItemRow: View {
    let item: SongItem
    let menu: AnyView

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.artist).foregroundStyle(.secondary)
                    Text("–").foregroundStyle(.tertiary)
                    Text(item.searchSong).fontWeight(.semibold)
                    if item.manualURL != nil {
                        Image(systemName: "link").font(.caption).foregroundStyle(.secondary)
                            .help(L("Specific video", "Vídeo concreto"))
                    }
                }
                .lineLimit(1)
                if item.needsFocus {
                    Text(L("Album · no focus track yet (searching the album name)", "Álbum · aún sin canción foco (se busca el nombre del álbum)"))
                        .font(.caption)
                        .foregroundStyle(Brand.purple)
                        .lineLimit(1)
                } else if let album = item.album {
                    Text(fmt(L("from %@", "de %@"), album))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let detail = detailText {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(detailColor)
                        .lineLimit(2)
                        .help(detail)
                }
            }
            Spacer(minLength: 8)
            StatusBadge(item: item)
            Menu {
                menu
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 4)
    }

    private var detailText: String? {
        var parts: [String] = []
        if let m = item.message, !m.isEmpty { parts.append(m) }
        if let n = item.matchNote, !n.isEmpty { parts.append(n) }
        if parts.isEmpty, item.status == .done, let t = item.videoTitle { parts.append(t) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var detailColor: Color {
        switch item.status {
        case .failed: return .red
        case .notFound, .waiting: return .orange
        default: return item.matchNote != nil ? .orange : .secondary
        }
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Brand.purple.opacity(0.10))
            Image(systemName: "music.note").foregroundStyle(Brand.purple.opacity(0.6))
            if let url = item.thumbnailURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    }
                }
            }
        }
        .frame(width: 80, height: 45)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct StatusBadge: View {
    let item: SongItem

    var body: some View {
        Group {
            switch item.status {
            case .pending:
                Label(L("Queued", "En cola"), systemImage: "clock").foregroundStyle(.secondary)
            case .searching:
                HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text(L("Finding video…", "Buscando vídeo…"))
                }
                .foregroundStyle(.secondary)
            case .downloading:
                HStack(spacing: 6) {
                    ProgressView(value: item.progress).frame(width: 70)
                    Text("\(Int(item.progress * 100))%").monospacedDigit()
                }
            case .converting:
                HStack(spacing: 6) {
                    Text(L("H.264", "H.264")).foregroundStyle(.secondary)
                    ProgressView(value: item.progress).frame(width: 70)
                    Text("\(Int(item.progress * 100))%").monospacedDigit()
                }
                .help(L("Converting to H.264 for Premiere / After Effects", "Convirtiendo a H.264 para Premiere / After Effects"))
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
            case .notFound:
                Label(L("Not found", "No encontrado"), systemImage: "magnifyingglass").foregroundStyle(.orange)
            case .waiting:
                Label(L("Not out yet", "Aún no ha salido"), systemImage: "hourglass").foregroundStyle(.orange)
            case .failed:
                Label(L("Failed", "Error"), systemImage: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
        .font(.caption)
        .labelStyle(.titleAndIcon)
    }
}
