import Foundation

// Run by CI: swiftc Sources/Core/*.swift Tests/main.swift -o selftest && ./selftest

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    if cond { print("  ok   \(msg)") } else { print("  FAIL \(msg)"); failures += 1 }
}

UserDefaults.standard.set("english", forKey: "language")

let list = """
Cano — “No tiene sentido” — Single
Carmen Lancho — “Depredador Natural” — Single
Alleh — “CUANDO SEA GRANDE” — Álbum - foco: muy rápido
Luis R Conriquez ft. Oswaldo NR — “YTLS” — Single
Bomba Estereo y DJ Snake — “Quiero (From the Motion Picture ‘Campeón Gabacho’)” — Single
Carlos Vives y Juanes - Moster Inc. — Single
Ozuna y De La Rose - Malas Decisiones\u{0020}
21 Savage — “Don’t Come Come Out The House” — Álbum
Slayyyter — “Wor$t man in America” — Álbum
LISA — “Christmas Came Early This Year” — Single
Rocío Jurado — “Rocío Jurado en Directo” — Álbum
Pink Floyd — “Dogs (Early version, Rough mix)” — Single
Bruce Springsteen & The E Street Band — “Live at Tower Theater, Philly 1975” — Álbum
Lacuei — La Positiva — Single
NAZZZ — me imagino — Single
KG970 - RELOAD
"""

print("Parsing the example list:")
let items = SongItem.parse(list)
for i in items { print("    [\(i.artist)] [\(i.song)] album=[\(i.album ?? "")] link=[\(i.manualURL ?? "")]") }
check(items.count == 16, "16 songs parsed (got \(items.count))")
func item(_ artist: String) -> SongItem? { items.first { $0.artist == artist } }
check(item("Cano")?.song == "No tiene sentido", "Cano quotes and Single removed")
check(item("Alleh")?.song == "muy rápido" && item("Alleh")?.album == "CUANDO SEA GRANDE", "foco: works")
check(item("Luis R Conriquez ft. Oswaldo NR")?.song == "YTLS", "ft. artist")
check(item("Bomba Estereo y DJ Snake")?.song == "Quiero (From the Motion Picture ‘Campeón Gabacho’)", "inner quotes kept")
check(item("Carlos Vives y Juanes")?.song == "Moster Inc.", "mixed separators")
check(item("Ozuna y De La Rose")?.song == "Malas Decisiones", "no tag")
check(item("21 Savage")?.album == "Don’t Come Come Out The House" && item("21 Savage")?.song == "", "album without focus keeps album name")
check(item("Slayyyter")?.album == "Wor$t man in America" && item("Slayyyter")?.needsFocus == true, "$ kept, album needs focus")
check(item("Slayyyter")?.searchSong == "Wor$t man in America", "album name is searched until there's a focus")
check(item("Rocío Jurado")?.album == "Rocío Jurado en Directo", "Álbum tag → album")
check(item("LISA")?.album == nil, "Single stays a song")
check(SongItem.parseLine("Rosalía - LUX (EP)")?.album == "LUX", "(EP) → album")
check(SongItem.parseLine("Rosalía\tLUX\tÁlbum")?.album == "LUX", "spreadsheet third column Álbum → album")
check(item("Lacuei")?.song == "La Positiva", "no quotes")
check(item("KG970")?.song == "RELOAD", "short line")

print("Pipe-separated list (Artist | Song | Type):")
let pipeList = """
Amaral, Manuel Carrasco | La Suerte (Versión Extendida) | Single + Vídeo
Dani Martín | Papá | Single + Vídeo
Claudia Arenas, Olivia Bay | Ellas | Single + Vídeo
Guille Toledano | Directo Luz de Gas | Vídeo
GALE | No Me Pares | Single
Tutu with Ñengo | RG4L | Single
Luck Ra | Bombón | Single
Natanael Cano, Tito Double P, Víctor Mendivil, Ovi | DMX | Single
Boza | Job 13:15 | Single
Burna Boy | Miracle | Single
Lous and the Yakuza | Lonely | Single
KG970 | LO MALO MOLA | Single + Vídeo
Marshal Ventura, Toni Quintana | Son de Amores | Single
Rosalía | LUX | Álbum
Rosalía | LUX | Álbum | Foco: Berghain
Slayyyter - Wor$t man in America | Álbum
"""
let pipes = SongItem.parse(pipeList)
for i in pipes { print("    [\(i.artist)] [\(i.song)] album=[\(i.album ?? "")]") }
check(pipes.count == 16, "16 songs (got \(pipes.count))")
check(pipes.first?.artist == "Amaral, Manuel Carrasco" && pipes.first?.song == "La Suerte (Versión Extendida)", "Single + Vídeo column dropped")
check(pipes.first { $0.artist == "Guille Toledano" }?.song == "Directo Luz de Gas", "Vídeo column dropped")
check(pipes.first { $0.artist == "Boza" }?.song == "Job 13:15", "colon in title kept")
check(pipes.first { $0.artist == "Rosalía" && $0.song.isEmpty }?.album == "LUX", "Álbum column → album without focus")
check(pipes.first { $0.artist == "Rosalía" && $0.song == "Berghain" }?.album == "LUX", "Álbum column + Foco")
check(pipes.last?.artist == "Slayyyter" && pipes.last?.album == "Wor$t man in America", "dash + pipe type")
for i in pipes {
    let back = SongItem.parseLine(i.asLine)
    check(back.map { $0.sameSong(as: i) } == true, "round trip \(i.asLine)")
}

print("Focus variants:")
let variants = [
    "Slayyyter — “Wor$t man in America” — Álbum - Focus: Nekromantik",
    "Slayyyter — “Wor$t man in America” — Álbum | FOCO: Nekromantik",
    "Slayyyter - Wor$t man in America (Focus: Nekromantik)",
    "Slayyyter\tWor$t man in America\tfoco: Nekromantik",
    "1. Slayyyter – Wor$t man in America – Album – Foco : “Nekromantik”",
]
for v in variants {
    let p = SongItem.parseLine(v)
    check(p?.artist == "Slayyyter" && p?.song == "Nekromantik" && p?.album == "Wor$t man in America",
          "\(v) → [\(p?.artist ?? "nil")] [\(p?.song ?? "")] album=[\(p?.album ?? "")]")
}

print("Links:")
let l = SongItem.parseLine("Rosalía - Berghain https://www.youtube.com/watch?v=abcdefghijk&t=3")
check(l?.song == "Berghain" && l?.manualURL?.contains("abcdefghijk") == true, "link split off")
check(SongItem.youTubeID(from: "https://youtu.be/abcdefghijk?si=x") == "abcdefghijk", "youtu.be")
check(SongItem.youTubeID(from: "https://www.youtube.com/shorts/abcdefghijk") == "abcdefghijk", "shorts")

print("Round trip (edit as text):")
for i in items + variants.compactMap({ SongItem.parseLine($0) }) {
    let back = SongItem.parseLine(i.asLine)
    check(back.map { $0.sameSong(as: i) } == true, "\(i.asLine)")
}

print("Matcher:")
let cands = [
    Candidate(id: "aaaaaaaaaaa", title: "Slayyyter - Nekromantik (Lyric Video)", channel: "Slayyyter", duration: 180, index: 0),
    Candidate(id: "bbbbbbbbbbb", title: "Nekromantik", channel: "Slayyyter - Topic", duration: 180, index: 1),
    Candidate(id: "ccccccccccc", title: "Slayyyter - Nekromantik (Official Music Video)", channel: "Slayyyter", duration: 200, index: 2),
    Candidate(id: "ddddddddddd", title: "Nekromantik cover", channel: "Random Guy", duration: 200, index: 3),
]
let pick = Matcher.choose(cands, artist: "Slayyyter", song: "Nekromantik")
check(pick.clip?.candidate.id == "ccccccccccc", "official video chosen (\(pick.clip?.candidate.title ?? "none"))")
check(pick.alternative?.candidate.id == "aaaaaaaaaaa", "lyric video as stand-in (before the topic audio)")

let cands2 = [
    Candidate(id: "eeeeeeeeeee", title: "Cano - No Tiene Sentido", channel: "Cano", duration: 190, index: 0),
    Candidate(id: "fffffffffff", title: "Cano - No Tiene Sentido (Visualizer)", channel: "Cano", duration: 190, index: 1),
]
check(Matcher.choose(cands2, artist: "Cano", song: "No tiene sentido").clip?.candidate.id == "eeeeeeeeeee", "plain upload on artist channel is the clip")
let cands3 = [
    Candidate(id: "ggggggggggg", title: "Alleh - Muy Rapido (Visualizer)", channel: "Alleh", duration: 190, index: 0),
]
let p3 = Matcher.choose(cands3, artist: "Alleh", song: "muy rápido")
check(p3.clip == nil && p3.alternative?.candidate.id == "ggggggggggg", "visualizer only → stand-in, accents ignored")
let cands4 = [
    Candidate(id: "hhhhhhhhhhh", title: "Bomba Estéreo, DJ Snake - Quiero (Video Oficial)", channel: "BombaEstereoVEVO", duration: 200, index: 0),
]
check(Matcher.choose(cands4, artist: "Bomba Estereo y DJ Snake", song: "Quiero (From the Motion Picture ‘Campeón Gabacho’)").clip != nil, "movie subtitle ignored")

print("Channels and typos (from real searches):")
check(Matcher.isOwnChannel("OzunaVEVO", artist: "Ozuna y De La Rose"), "VEVO channel is own")
check(Matcher.isOwnChannel("De La Rose", artist: "Ozuna y De La Rose"), "featured artist channel is own")
check(!Matcher.isOwnChannel("Ozo Vibes Daily", artist: "Ozuna y De La Rose"), "fan channel is not own")
check(!Matcher.isOwnChannel("Bad Bunny jr", artist: "Bad Bunny"), "look-alike channel is not own")
check(Matcher.isOwnChannel("Slayyyter - Topic", artist: "Slayyyter"), "Topic channel is own")
check(Matcher.isOwnChannel("BombaEstereoVEVO", artist: "Bomba Estereo y DJ Snake"), "VEVO with spaces")
let fans = [
    Candidate(id: "iiiiiiiiiii", title: "Ozuna - Malas Decisiones (Official Music Video)", channel: "Ozo Vibes Daily", duration: 200, index: 0),
    Candidate(id: "jjjjjjjjjjj", title: "Ozuna, De La Rose - Malas Decisiones (Video Oficial)", channel: "Ozuna", duration: 200, index: 1),
]
check(Matcher.choose(fans, artist: "Ozuna y De La Rose", song: "Malas Decisiones").clip?.candidate.id == "jjjjjjjjjjj", "artist channel beats fan re-upload")
let fake = [
    Candidate(id: "kkkkkkkkkkk", title: "Bad bunny  dtmf  video official", channel: "Bad Bunny jr", duration: 240, index: 0),
    Candidate(id: "lllllllllll", title: "BAD BUNNY - DtMF (Visualizer) | DeBÍ TiRAR MáS FOToS", channel: "Bad Bunny", duration: 240, index: 1),
]
let pf = Matcher.choose(fake, artist: "Bad Bunny", song: "DtMF")
check(pf.alternative?.candidate.id == "lllllllllll", "artist's visualizer kept as stand-in")
check(pf.clip == nil || pf.clip?.result.ownChannel == false, "fan 'official' not trusted (\(pf.clip?.candidate.channel ?? "none"))")
check(Matcher.correctedName(song: "Moster Inc.", title: "Carlos Vives, Juanes - Monster Inc. (Official Audio)") == "Monster Inc.", "typo corrected: \(Matcher.correctedName(song: "Moster Inc.", title: "Carlos Vives, Juanes - Monster Inc. (Official Audio)") ?? "nil")")
check(Matcher.correctedName(song: "Nekromantik", title: "Slayyyter - nekromantik! (Official Video)") == nil, "no correction when only punctuation differs")

print("Different song by the same artist:")
let wrongName = [
    Candidate(id: "mmmmmmmmmmm", title: "Ozuna - Malas Decisiones (Official Music Video)", channel: "Ozo Vibes Daily", duration: 200, index: 0),
    Candidate(id: "nnnnnnnnnnn", title: "Ozuna x De La Rose - Malas Ideas (Video Oficial)", channel: "Ozuna", duration: 200, index: 1),
    Candidate(id: "ooooooooooo", title: "Ozuna - Malas Noches (Video Oficial)", channel: "Ozuna", duration: 200, index: 2),
]
let wn = Matcher.choose(wrongName, artist: "Ozuna y De La Rose", song: "Malas Decisiones")
check(wn.clip.map { $0.candidate.id != "nnnnnnnnnnn" && $0.candidate.id != "ooooooooooo" } ?? true, "a different song by the same artists is never taken")
let solo = Matcher.choose([wrongName[2]], artist: "Ozuna y De La Rose", song: "Malas Decisiones")
check(solo.clip == nil, "a video without the featured artist isn't taken")

print("Long songs and stand-ins:")
let dogs = [Candidate(id: "ppppppppppp", title: "Pink Floyd - Dogs (Early version, Rough mix) [Official Audio]", channel: "Pink Floyd", duration: 1050, index: 0)]
check(Matcher.choose(dogs, artist: "Pink Floyd", song: "Dogs (Early version, Rough mix)").alternative != nil, "a 17-minute song is not skipped")
let album = [Candidate(id: "qqqqqqqqqqq", title: "Pink Floyd - Animals (Full Album)", channel: "Pink Floyd", duration: 2500, index: 0)]
check(Matcher.choose(album, artist: "Pink Floyd", song: "Dogs").alternative == nil && Matcher.choose(album, artist: "Pink Floyd", song: "Dogs").clip == nil, "a full-album upload is skipped")
let lyricVsCover = [
    Candidate(id: "rrrrrrrrrrr", title: "Song A", channel: "Artist X - Topic", duration: 200, index: 0),
    Candidate(id: "sssssssssss", title: "Artist X - Song A (Lyric Video)", channel: "Artist X", duration: 200, index: 1),
]
check(Matcher.choose(lyricVsCover, artist: "Artist X", song: "Song A").alternative?.candidate.id == "sssssssssss", "lyric video beats the audio with the cover")

print("From the real searches (LISA, Pink Floyd):")
let lisa = [
    Candidate(id: "ttttttttttt", title: "LISA - Christmas Came Early (Visualizer)", channel: "LLOUD Official", duration: 176, index: 0),
    Candidate(id: "uuuuuuuuuuu", title: "LISA - Christmas Came Early (Visualizer) REACTION", channel: "The AMP Theory", duration: 648, index: 1),
]
let pl = Matcher.choose(lisa, artist: "LISA", song: "Christmas Came Early This Year")
check(pl.alternative?.candidate.id == "ttttttttttt" && pl.alternative?.result.ownChannel == true, "LISA visualizer on her label channel is found")
check(Matcher.correctedName(song: "Christmas Came Early This Year", title: lisa[0].title) == "Christmas Came Early", "name shortened to the real title")
let floyd = [
    Candidate(id: "vvvvvvvvvvv", title: "Dogs (Early Version Rough Mix)", channel: "Pink Floyd", duration: 1069, index: 0),
    Candidate(id: "wwwwwwwwwww", title: "Pink Floyd - Dogs (Early Version Rough Mix - Official Visualizer)", channel: "Pink Floyd", duration: 1073, index: 1),
]
let pf2 = Matcher.choose(floyd, artist: "Pink Floyd", song: "Dogs (Early version, Rough mix)")
check(pf2.clip == nil && pf2.alternative?.candidate.id == "wwwwwwwwwww", "Pink Floyd: visualizer beats the audio track")
check(!Matcher.titleIsShorterName("Malas Decisiones", title: "Ozuna x De La Rose - Malas Ideas (Video Oficial)"), "different song is not a shorter name")

print("LISA official visualizer vs fan breakdown:")
check(Matcher.isOwnChannel("LISAOfficialVEVO", artist: "LISA"), "LISAOfficialVEVO is LISA's channel")
let lisa2 = [
    Candidate(id: "xxxxxxxxxxx", title: "LISA - Christmas Came Early | Everything You Missed In The Music Video", channel: "Pop Insider", duration: 500, index: 0),
    Candidate(id: "DJ4v8fUcTvA", title: "LISA - Christmas Came Early (Visualizer)", channel: "LISAOfficialVEVO", duration: 176, index: 1),
]
let pl2 = Matcher.choose(lisa2, artist: "LISA", song: "Christmas Came Early")
check(pl2.clip == nil && pl2.alternative?.candidate.id == "DJ4v8fUcTvA", "fan breakdown rejected, official visualizer chosen")

print("Cookies:")
check(Browsers.isCookieError("ERROR: could not find chrome cookies database in \"/Users/x/Library/Application Support/Google/Chrome\""), "Chrome cookie error recognised")
check(Browsers.argument(for: "") == nil, "no browser → no cookies")
check(Browsers.argument(for: "chrome") == nil || Browsers.isInstalled("chrome"), "missing browser → no cookies")

print("Collaboration channels:")
let dmxArtist = "Natanael Cano, Tito Double P, Víctor Mendivil, Ovi"
check(Matcher.isOwnChannel("Natanael Cano and 4 more", artist: dmxArtist), "“Natanael Cano and 4 more” is the artist's channel")
check(Matcher.isOwnChannel("Natanael Cano y 4 más", artist: dmxArtist), "Spanish “y 4 más”")
check(Matcher.isOwnChannel("Tito Double P, Natanael Cano", artist: dmxArtist), "list of channels")
check(!Matcher.isOwnChannel("Corridos Fans and 2 more", artist: dmxArtist), "unknown channels still not trusted")

print("Old save file:")
let oldJSON = """
[{"id":"6B0D8D31-4C8E-4B39-9C55-0E1B3E0F2A11","name":"Lanzamientos","date":786000000,"items":[{"id":"7C0D8D31-4C8E-4B39-9C55-0E1B3E0F2A11","artist":"Cano","song":"No tiene sentido","status":"done","progress":1}],"state":"finished","attempts":0}]
"""
let jobs = try? JobCoding.decoder().decode([ReleaseJob].self, from: Data(oldJSON.utf8))
check(jobs?.first?.items.first?.status == .done, "old jobs.json loads")
if let jobs, let data = try? JobCoding.encoder().encode(jobs) {
    let again = try? JobCoding.decoder().decode([ReleaseJob].self, from: data)
    check(again?.first?.date == jobs.first?.date, "save/load round trip")
}

print(failures == 0 ? "\nALL TESTS PASSED" : "\n\(failures) TEST(S) FAILED")
exit(failures == 0 ? 0 : 1)
