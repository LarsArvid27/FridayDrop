import SwiftUI
import AppKit

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label(L("General", "General"), systemImage: "gearshape") }
            DownloadSettings()
                .tabItem { Label(L("Downloads", "Descargas"), systemImage: "arrow.down.circle") }
            ToolsSettings()
                .tabItem { Label(L("Tools", "Herramientas"), systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 560)
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var store: JobStore
    @AppStorage("language") private var language = "system"
    @AppStorage("defaultWeekday") private var weekday = 6
    @AppStorage("defaultHour") private var hour = 7
    @AppStorage("defaultMinute") private var minute = 30
    @AppStorage("keepAwake") private var keepAwake = true
    @State private var launchAtLogin = false
    @State private var loginError: String? = nil

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            hour = c.hour ?? 7
            minute = c.minute ?? 30
        })
    }

    private func weekdayName(_ n: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Lang.locale
        let s = cal.weekdaySymbols[(n - 1) % 7]
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    var body: some View {
        Form {
            Picker(L("Language", "Idioma"), selection: $language) {
                ForEach(Lang.allCases) { l in Text(l.label).tag(l.rawValue) }
            }

            Section {
                Picker(L("New release days are on", "Los nuevos días de lanzamiento son el"), selection: $weekday) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { n in Text(weekdayName(n)).tag(n) }
                }
                DatePicker(L("Default download time", "Hora de descarga por defecto"), selection: time, displayedComponents: .hourAndMinute)
                Text(L("Used when you create a new release day. You can change the time on each one.",
                       "Se usa al crear un nuevo día de lanzamiento. Puedes cambiar la hora en cada uno."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(L("Keep the Mac awake when downloads are scheduled", "Mantener el Mac despierto cuando haya descargas programadas"), isOn: $keepAwake)
                    .onChange(of: keepAwake) { _ in store.updateKeepAwake() }
                Toggle(L("Open Friday Drop when I log in", "Abrir Friday Drop al iniciar sesión"), isOn: Binding(
                    get: { launchAtLogin },
                    set: { on in
                        loginError = store.setLaunchAtLogin(on)
                        launchAtLogin = store.launchAtLogin
                    }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.orange)
                }
                Button(L("Show Scheduler Log", "Ver registro de programación")) {
                    if !FileManager.default.fileExists(atPath: SchedulerLog.url.path) { SchedulerLog.write("Log created") }
                    NSWorkspace.shared.activateFileViewerSelecting([SchedulerLog.url])
                }
                Text(L("Friday Drop needs to be open (it lives in the menu bar) for scheduled downloads to run. If the Mac is asleep at the scheduled time, downloads start as soon as it wakes. On a laptop, keep it plugged in with the lid open.",
                       "Friday Drop tiene que estar abierto (vive en la barra de menús) para que se hagan las descargas programadas. Si el Mac está en reposo a la hora programada, las descargas empiezan en cuanto se despierta. En un portátil, déjalo enchufado y con la tapa abierta."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = store.launchAtLogin }
    }
}

struct DownloadSettings: View {
    @AppStorage("defaultFolder") private var folder = Prefs.fallbackFolder
    @AppStorage("datedSubfolder") private var datedSubfolder = true
    @AppStorage("maxHeight") private var maxHeight = 0
    @AppStorage("preferH264") private var preferH264 = true
    @AppStorage("concurrency") private var concurrency = 2
    @AppStorage("retryEnabled") private var retryEnabled = true
    @AppStorage("retryMinutes") private var retryMinutes = 30
    @AppStorage("maxAttempts") private var maxAttempts = 12
    @AppStorage("cookiesBrowser") private var cookiesBrowser = ""

    var body: some View {
        Form {
            Section(L("Where", "Dónde")) {
                LabeledContent(L("Default folder", "Carpeta por defecto")) {
                    HStack {
                        Text(prettyPath(folder)).lineLimit(1).truncationMode(.middle)
                        Button(L("Choose…", "Elegir…")) { chooseFolder() }
                    }
                }
                Toggle(L("Put each release day in its own dated folder", "Guardar cada día de lanzamiento en su propia carpeta con fecha"), isOn: $datedSubfolder)
            }

            Section(L("Quality", "Calidad")) {
                Picker(L("Maximum resolution", "Resolución máxima"), selection: $maxHeight) {
                    Text(L("Best available (4K when there is)", "La mejor disponible (4K si hay)")).tag(0)
                    Text("2160p (4K)").tag(2160)
                    Text("1440p").tag(1440)
                    Text("1080p").tag(1080)
                    Text("720p").tag(720)
                }
                Toggle(L("Convert to H.264 MP4 (for Premiere and After Effects)", "Convertir a MP4 H.264 (para Premiere y After Effects)"), isOn: $preferH264)
                Text(L("YouTube only has H.264 up to 1080p. Higher resolutions come as VP9/AV1 and are converted with the Mac's video encoder, which takes a little longer.",
                       "YouTube solo tiene H.264 hasta 1080p. Las resoluciones más altas vienen en VP9/AV1 y se convierten con el codificador de vídeo del Mac, lo que tarda un poco más."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Stepper(fmt(L("Download %@ at a time", "Descargar %@ a la vez"), String(concurrency)), value: $concurrency, in: 1...4)
            }

            Section(L("Retries", "Reintentos")) {
                Toggle(L("Keep trying for videos that aren't out yet", "Seguir intentándolo con los vídeos que aún no han salido"), isOn: $retryEnabled)
                if retryEnabled {
                    Stepper(fmt(L("Every %@ minutes", "Cada %@ minutos"), String(retryMinutes)), value: $retryMinutes, in: 5...180, step: 5)
                    Stepper(fmt(L("Up to %@ tries", "Hasta %@ intentos"), String(maxAttempts)), value: $maxAttempts, in: 1...48)
                }
                Text(L("Some videos premiere hours after the song comes out. Friday Drop checks again until they appear.",
                       "Algunos vídeos se estrenan horas después de la canción. Friday Drop vuelve a comprobar hasta que aparecen."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("If YouTube blocks downloads", "Si YouTube bloquea las descargas")) {
                Picker(L("Use cookies from", "Usar cookies de"), selection: $cookiesBrowser) {
                    Text(L("Nothing (default)", "Nada (por defecto)")).tag("")
                    ForEach(Browsers.all, id: \.id) { b in Text(b.name).tag(b.id) }
                }
                if !cookiesBrowser.isEmpty && !Browsers.isInstalled(cookiesBrowser) {
                    Label(fmt(L("%@ isn't on this Mac, so downloads run without cookies.", "%@ no está en este Mac, así que se descarga sin cookies."),
                              Browsers.name(cookiesBrowser)), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text(L("Only turn this on if downloads fail with a “confirm you're not a bot” message. It uses your YouTube sign-in from that browser. Safari also needs Full Disk Access for Friday Drop.",
                       "Actívalo solo si las descargas fallan con un mensaje de «confirma que no eres un bot». Usa tu sesión de YouTube de ese navegador. Con Safari, Friday Drop también necesita Acceso total al disco."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}

struct ToolsSettings: View {
    @EnvironmentObject var store: JobStore
    @AppStorage("autoUpdate") private var autoUpdate = true

    var body: some View {
        Form {
            Section(L("Helper tools", "Herramientas auxiliares")) {
                toolRow("yt-dlp", path: Tools.ytdlp, detail: store.ytdlpVersion)
                toolRow("ffmpeg", path: Tools.ffmpeg, detail: nil)
                toolRow("Deno", path: Tools.deno, detail: nil)
                Text(L("yt-dlp downloads the videos, ffmpeg joins video and audio into one MP4, and Deno lets yt-dlp read YouTube's pages.",
                       "yt-dlp descarga los vídeos, ffmpeg une vídeo y audio en un MP4 y Deno permite a yt-dlp leer las páginas de YouTube."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Toggle(L("Update yt-dlp automatically before downloading", "Actualizar yt-dlp automáticamente antes de descargar"), isOn: $autoUpdate)
                HStack {
                    if store.installing {
                        ProgressView().controlSize(.small)
                        Text(store.installStatus).font(.callout)
                    } else if !store.toolsReady {
                        Button(L("Install Missing Tools", "Instalar las que faltan")) { store.installTools() }
                            .buttonStyle(.borderedProminent)
                            .tint(Brand.purple)
                    }
                    Spacer()
                    Button(L("Reinstall / Update All", "Reinstalar / Actualizar todo")) { store.installTools(force: true) }
                        .disabled(store.installing)
                    Button(L("Show Tools Folder", "Mostrar carpeta de herramientas")) {
                        NSWorkspace.shared.open(Tools.binDir)
                    }
                }
                if !store.installing && !store.installStatus.isEmpty {
                    Text(store.installStatus).font(.caption).foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L("YouTube changes often. If downloads suddenly stop working, click Reinstall / Update All.",
                       "YouTube cambia a menudo. Si las descargas dejan de funcionar de repente, pulsa Reinstalar / Actualizar todo."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear { store.refreshTools() }
    }

    private func toolRow(_ name: String, path: String?, detail: String?) -> some View {
        LabeledContent(name) {
            if let path {
                VStack(alignment: .trailing, spacing: 2) {
                    Label(detail ?? L("Installed", "Instalado"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(prettyPath(path)).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Label(L("Missing", "Falta"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}
