import SwiftUI
import AppKit

private func markdown(_ s: String) -> Text {
    Text((try? AttributedString(markdown: s)) ?? AttributedString(s))
}

private var listHelp: String {
    L("One per line: **Artist - Song** or **Artist | Song | Single**. Columns pasted from a spreadsheet work too. For albums, add **Focus: Song** (or **Foco: Song**) and only that song is downloaded. To force a specific video, add its YouTube link to the line.",
      "Una por línea: **Artista - Canción** o **Artista | Canción | Single**. También puedes pegar columnas de una hoja de cálculo. Para álbumes, añade **Foco: Canción** (o **Focus: Canción**) y solo se descarga esa canción. Para forzar un vídeo concreto, añade su enlace de YouTube a la línea.")
}

/// Big text box with a live preview of what was understood.
struct ListEditor: View {
    @Binding var text: String

    private var parsed: [SongItem] { SongItem.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            markdown(listHelp)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HSplitView {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                    if text.isEmpty {
                        Text(L("Rosalía - Song Name\nBad Bunny - Another Song\nHarry Styles - Third Song",
                               "Rosalía - Nombre de la canción\nBad Bunny - Otra canción\nLeiva - Tercera canción"))
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 5)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minWidth: 300)

                VStack(alignment: .leading, spacing: 0) {
                    Text(parsed.count == 1 ? L("1 song", "1 canción") : fmt(L("%@ songs", "%@ canciones"), String(parsed.count)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(8)
                    List(parsed) { p in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.searchSong).fontWeight(.medium).lineLimit(1)
                            Text(p.needsFocus ? "\(p.artist) · \(L("Album, no focus yet", "Álbum, sin foco"))"
                                 : (p.album.map { "\(p.artist) · \($0)" } ?? p.artist))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if p.manualURL != nil {
                                Label(L("(link)", "(enlace)"), systemImage: "link").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
                .frame(minWidth: 200, idealWidth: 240)
            }
            .frame(minHeight: 300)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
        }
    }
}

struct AddSongsSheet: View {
    let onAdd: ([SongItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Add songs", "Añadir canciones")).font(.title2.weight(.bold))
            ListEditor(text: $text)
            HStack {
                Button {
                    if let s = NSPasteboard.general.string(forType: .string) {
                        text = text.isEmpty ? s : text + "\n" + s
                    }
                } label: {
                    Label(L("Paste from Clipboard", "Pegar del portapapeles"), systemImage: "doc.on.clipboard")
                }
                Spacer()
                Button(L("Cancel", "Cancelar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Add", "Añadir")) {
                    onAdd(SongItem.parse(text))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
                .disabled(SongItem.parse(text).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 760, height: 520)
    }
}

struct EditListSheet: View {
    let onSave: ([SongItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(initial: String, onSave: @escaping ([SongItem]) -> Void) {
        self.onSave = onSave
        _text = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Edit list", "Editar lista")).font(.title2.weight(.bold))
            Text(L("Change, add or delete lines. Songs you don't touch keep what was already downloaded; new or changed ones are downloaded.",
                   "Cambia, añade o borra líneas. Las canciones que no toques conservan lo ya descargado; las nuevas o cambiadas se descargan."))
                .font(.callout)
            ListEditor(text: $text)
            HStack {
                Spacer()
                Button(L("Cancel", "Cancelar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Save", "Guardar")) {
                    onSave(SongItem.parse(text))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
            }
        }
        .padding(20)
        .frame(width: 760, height: 560)
    }
}

struct EditSongSheet: View {
    let item: SongItem
    let onSave: (_ artist: String, _ song: String, _ album: String?, _ link: String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var artist: String
    @State private var song: String
    @State private var isAlbum: Bool
    @State private var album: String
    @State private var link: String

    init(item: SongItem, onSave: @escaping (_ artist: String, _ song: String, _ album: String?, _ link: String?) -> Void) {
        self.item = item
        self.onSave = onSave
        _artist = State(initialValue: item.artist)
        _song = State(initialValue: item.song)
        _isAlbum = State(initialValue: item.album != nil)
        _album = State(initialValue: item.album ?? "")
        _link = State(initialValue: item.manualURL ?? "")
    }

    private var linkValid: Bool { link.trimmed.isEmpty || SongItem.youTubeID(from: link) != nil }
    private var canSave: Bool {
        !artist.trimmed.isEmpty && linkValid && (isAlbum ? !album.trimmed.isEmpty : !song.trimmed.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Edit song", "Editar canción")).font(.title2.weight(.bold))

            Form {
                TextField(L("Artist", "Artista"), text: $artist)
                Toggle(L("It's an album or EP (download only the focus track)", "Es un álbum o EP (descargar solo el foco)"), isOn: $isAlbum)
                    .onChange(of: isAlbum) { on in
                        if on && album.trimmed.isEmpty {
                            // The name typed so far is the album's: move it, then ask for the focus track.
                            album = song
                            song = ""
                        } else if !on && song.trimmed.isEmpty {
                            song = album
                        }
                    }
                if isAlbum {
                    TextField(L("Album / EP", "Álbum / EP"), text: $album)
                    TextField(L("Focus track", "Canción foco"), text: $song,
                              prompt: Text(L("Not known yet: searches the album name", "Aún no se sabe: se busca el nombre del álbum")))
                } else {
                    TextField(L("Song", "Canción"), text: $song)
                }
                TextField(L("YouTube link (optional)", "Enlace de YouTube (opcional)"), text: $link,
                          prompt: Text("https://www.youtube.com/watch?v=…"))
                if !linkValid {
                    Text(L("That doesn't look like a YouTube link.", "Eso no parece un enlace de YouTube."))
                        .font(.caption).foregroundStyle(.red)
                } else {
                    Text(L("Leave the link empty to search automatically.", "Deja el enlace vacío para buscar automáticamente."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            if item.status == .done {
                Label(L("If you change the song, it will be downloaded again.", "Si cambias la canción, se volverá a descargar."),
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button(L("Cancel", "Cancelar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Save", "Guardar")) {
                    onSave(artist, song, isAlbum ? album : nil, link)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

struct LinkSheet: View {
    let item: SongItem
    let onSave: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var url: String

    init(item: SongItem, onSave: @escaping (String?) -> Void) {
        self.item = item
        self.onSave = onSave
        _url = State(initialValue: item.manualURL ?? "")
    }

    private var valid: Bool { url.trimmed.isEmpty || SongItem.youTubeID(from: url) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Use a specific video", "Usar un vídeo concreto")).font(.title2.weight(.bold))
            Text(fmt(L("Paste the YouTube link for %@. Leave it empty to go back to automatic search.",
                       "Pega el enlace de YouTube de %@. Déjalo vacío para volver a la búsqueda automática."), item.display))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField(L("YouTube link", "Enlace de YouTube"), text: $url, prompt: Text("https://www.youtube.com/watch?v=…"))
                    .textFieldStyle(.roundedBorder)
                Button {
                    if let s = NSPasteboard.general.string(forType: .string) { url = s.trimmed }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                }
                .help(L("Paste from Clipboard", "Pegar del portapapeles"))
            }
            HStack {
                Spacer()
                Button(L("Cancel", "Cancelar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Save", "Guardar")) {
                    onSave(url.trimmed.isEmpty ? nil : url.trimmed)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
                .disabled(!valid)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

/// Albums that still have no focus track: copy the list, or type the focus tracks here.
struct MissingFocusSheet: View {
    let items: [SongItem]
    let onSave: ([UUID: String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var focus: [UUID: String] = [:]
    @State private var copied = false

    private var listText: String {
        items.map { "\($0.artist) — \($0.album ?? "")" }.joined(separator: "\n")
    }

    private func binding(_ id: UUID) -> Binding<String> {
        Binding(get: { focus[id] ?? "" }, set: { focus[id] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Albums without a focus track", "Álbumes sin canción foco")).font(.title2.weight(.bold))
            Text(L("Type the focus track of each one, or copy the list to ask for them. Empty ones stay as they are.",
                   "Escribe la canción foco de cada uno, o copia la lista para pedirlas. Los que dejes vacíos se quedan igual."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(items) { it in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(it.album ?? "").fontWeight(.semibold).lineLimit(1)
                        Text(it.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TextField(L("Focus track", "Canción foco"), text: binding(it.id))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
            .frame(minHeight: 160)

            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(listText, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? L("Copied", "Copiada") : L("Copy List", "Copiar lista"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Spacer()
                Button(L("Cancel", "Cancelar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Save", "Guardar")) {
                    onSave(focus)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.purple)
                .disabled(!focus.values.contains { !$0.trimmed.isEmpty })
            }
        }
        .padding(20)
        .frame(width: 600, height: 460)
    }
}
