import DotrinoNative
import DotrinoNativeBluetooth
import DotrinoNativeUI
import Foundation
import UIKit

/// The songbook and what the screens show, on the main thread: the same state and actions as
/// the PWA's src/state.js. The store is THIS account's (`songbook-<pid>`); when the phone is
/// paired, the backup in the vault carries `songbook.songs` to the PWA and the other devices.
@MainActor
final class AppModel: ObservableObject {
    enum Screen: Equatable { case library, song, edit, web }
    /// How the library is sorted (with «All»; a list and «★» go in their own order).
    enum Sort: Equatable { case title, artist }
    /// The «★» filter: the starred songs, in their own order like a list. That order is kept in
    /// `songbook.lists` as one more entry with this id, which is not shown among the lists.
    static let starred = "starred"

    /// What is being written or reviewed in the editor.
    struct Draft: Equatable {
        var id: String?
        var title = ""
        var artist = ""
        var key = ""
        var body = ""
        var source: String?
        /// What an import brings and is not edited (speed, fingerings…).
        var extra: SongDraft?
    }

    @Published var problem: String?
    @Published var noProfile = false
    @Published var booted = false
    @Published var songs: [Song] = [] { didSet { sortedAll = [:]; refreshVisible() } }
    /// Your lists, sorted by name.
    @Published var lists: [SongList] = [] { didSet { refreshVisible() } }
    /// The order of the starred songs (the «★» filter).
    @Published var starOrder: [String] = [] { didSet { refreshVisible() } }
    /// The list that filters the library (nil = all). Like a tab: it does not outlive the app.
    @Published var listFilter: String? { didSet { refreshVisible() } }
    /// The songs as the library shows them (list, search, sort). Computed here once per change of
    /// the songs or the filters, not in each redraw of the views.
    @Published private(set) var visible: [Song] = []
    /// Each song's folded texts (no accents, lower case), made once and again only when it changes.
    var searchKeys: [String: SearchKey] = [:]
    /// Every song in each sort, made once while the songs stay the same: typing a search only
    /// filters it.
    private var sortedAll: [Sort: [Song]] = [:]
    /// Instruments, font size and diagrams of THIS device (not synced).
    @Published var view = AppModel.firstView()
    /// A song is scrolling by itself.
    var scrolling = false { didSet { applyAwake() } }
    @Published var screen: Screen = .library
    /// The tuner, open over whatever screen.
    @Published var tuner = false
    @Published var currentId: String?
    @Published var draft: Draft?
    @Published var toast: String?
    @Published var filter = "" { didSet { if filter != oldValue { refreshVisible() } } }
    @Published var sort: Sort = .title { didSet { if sort != oldValue { refreshVisible() } } }
    @Published var webQuery = ""
    @Published var topbarProfile: DotrinoTopbarProfile?
    /// «Recibir» / «Compartir cerca», open (ShareScreen.swift).
    @Published var share: ShareMode?
    /// The songs ticked in the library to do something with all of them at once.
    @Published var selected: Set<String> = []
    /// This phone's profile (nil in the `-demo` store): who shares and receives.
    private(set) var profile: Profile?
    /// THE BLUETOOTH of «Compartir cerca»: on only while that sheet is open (it tells whoever is
    /// near that a Dotrino device is there). The first time, iOS asks for the permission.
    let bluetooth = BluetoothDirect()

    private var store: DotrinoStore?
    private var backup: VaultBackup?
    private var syncTask: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var booting = false

    var current: Song? { songs.first { $0.id == currentId } }

    func boot() async {
        if booted || booting { return }
        booting = true
        defer { booting = false }
        #if DEBUG
        // `-demo` (only in debug builds): a store of its own with a sample song, without a profile,
        // for the simulator's screenshots. `-demoSong` opens the song.
        if CommandLine.arguments.contains("-demo") {
            do {
                // `-demo300`: a store of its own with 300 invented songs, to measure the library.
                let many = CommandLine.arguments.contains("-demo300")
                let s = try DotrinoStore(app: many ? "songbook-demo300" : "songbook-demo")
                store = s
                if many, try s.listThread(Repo.songs).count < 300 {
                    let words = ["luna", "camino", "río", "canción", "noche", "corazón", "mañana", "viento", "fuego", "mar", "ciudad", "tiempo"]
                    let chords = ["C", "G", "Am", "F", "Em", "D", "Bm", "E7"]
                    for i in 0..<300 {
                        var d = SongDraft()
                        d.title = "\(words[i % 12].capitalized) \(words[(i / 12) % 12]) \(i)"
                        d.artist = "Grupo \(i % 37)"
                        d.body = (0..<40).map { k in
                            k % 2 == 0 ? "\(chords[(i + k) % 8])       \(chords[(i + k + 3) % 8])" : "Línea \(k) de la \(words[(i + k) % 12]) número \(i), con acentos: ñandú, acción"
                        }.joined(separator: "\n")
                        try s.appendMessage(Repo.songs, Repo.entry(Repo.make(d, id: "many\(i)")))
                    }
                }
                if !many, try s.listThread(Repo.songs).isEmpty {
                    var d = SongDraft()
                    d.title = "Canción de prueba"; d.artist = "Grupo de ejemplo"; d.speed = 4
                    d.body = "[Intro]\nC  G  Am  F\n\n[Verso]\nC              G\nEsta es una letra de prueba\nAm                 F\npara ver los acordes encima\nC          G/B        Am\nde cada sílaba que se canta\n\n{c: Coro}\nLa [F]vida va [G]sonando en [C]Do\nY [Am]vuelve a [Dm7]empezar [G7]otra vez"
                    try s.appendMessage(Repo.songs, Repo.entry(Repo.make(d, id: "demo")))
                }
                // A second song, for «previous / next» and the lists.
                if !many, try !s.listThread(Repo.songs).contains(where: { $0["id"]?.string == "demo2" }) {
                    var d = SongDraft()
                    d.title = "Segunda canción"; d.artist = "Otro grupo"
                    d.body = "Em        D\nOtra letra de prueba\nC         G\npara pasar de una a otra"
                    try s.appendMessage(Repo.songs, Repo.entry(Repo.make(d, id: "demo2")))
                }
                try reload()
                booted = true
                if CommandLine.arguments.contains("-demoSong") { open("demo") }
            } catch { problem = t("errors.other", ["message": "\(error)"]) }
            return
        }
        #endif
        do {
            let p = try Profile.fromPhone()
            let account = (p.pid ?? "default").lowercased().replacingOccurrences(of: "[^a-z0-9-]", with: "-", options: .regularExpression)
            let s = try DotrinoStore(app: "songbook-" + account)
            store = s
            profile = p
            if p.vault != nil { backup = VaultBackup(profile: p, store: s, owns: { $0 == Repo.songs || $0 == Repo.lists }) }
            topbarProfile = p.topbar
            try reload()
            booted = true
            if backup != nil {
                loop = Task { [weak self] in
                    while !Task.isCancelled { self?.syncSoon(0); try? await Task.sleep(nanoseconds: 300_000_000_000) }
                }
            }
        } catch let e as Profile.ProfileError {
            noProfile = e.code == "no-profile" || e.code == "no-profile-keys"
            problem = noProfile ? t("native.noProfile") : t("errors.other", ["message": e.code])
        } catch { problem = t("errors.other", ["message": "\(error)"]) }
    }

    /// ANOTHER PROFILE (switched, created, adopted from the bar's menu): everything starts again.
    func reboot() async {
        loop?.cancel(); syncTask?.cancel()
        store = nil; backup = nil; profile = nil; share = nil; booted = false; noProfile = false; problem = nil
        songs = []; lists = []; starOrder = []; listFilter = nil; currentId = nil; draft = nil; screen = .library; topbarProfile = nil
        await boot()
    }

    private func reload() throws {
        guard let s = store else { return }
        songs = try s.listThread(Repo.songs).compactMap(Repo.song)
        setLists(try s.listThread(Repo.lists).compactMap(Repo.list))
        if let f = listFilter, f != Self.starred, !lists.contains(where: { $0.id == f }) { listFilter = nil }
    }

    // MARK: the backup (silent, as in the PWA: the store does it)

    func syncSoon(_ delay: Double) {
        guard let b = backup else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if Task.isCancelled { return }
            do {
                let r = try await b.sync()
                if !r.changed.isEmpty { try? self?.reload() }
            } catch { print("songbook: vault backup failed:", error) }
        }
    }

    private func wrote() { syncSoon(1.5) }
    fileprivate func listsWrote() { wrote() }
    fileprivate var storeForLists: DotrinoStore? { store }

    func say(_ msg: String) { toast = msg }

    // MARK: songs

    private func need() throws -> DotrinoStore {
        guard let s = store else { throw SongbookError(description: "songbook: not booted", code: "not-booted") }
        return s
    }

    private func upsert(_ s: Song) {
        if let i = songs.firstIndex(where: { $0.id == s.id }) { songs[i] = s } else { songs.append(s) }
    }

    func open(_ id: String) { currentId = id; screen = .song }

    func back() {
        switch screen {
        case .edit:
            if let id = draft?.id { draft = nil; open(id) } else { draft = nil; screen = .library }
        default:
            screen = .library; draft = nil
        }
    }

    /// Changes fields of a song and saves them (transpose, speed, instrument…).
    func patch(_ id: String, _ f: (inout Song) -> Void) {
        guard var s = songs.first(where: { $0.id == id }) else { return }
        f(&s)
        s.ts = Repo.now()
        upsert(s)
        do { try need().appendMessage(Repo.songs, Repo.entry(s)); wrote() }
        catch { print("songbook: save failed:", error); say(errorText(error)) }
    }

    func startEdit(_ d: Draft = Draft()) { draft = d; screen = .edit }

    func edit(_ s: Song) {
        startEdit(Draft(id: s.id, title: s.title, artist: s.artist, key: s.key ?? "", body: s.body, source: s.source))
    }

    /// What arrives from outside (pasted, from a site) goes to the editor to be reviewed.
    func review(_ d: SongDraft) {
        startEdit(Draft(title: d.title, artist: d.artist, key: d.key ?? "", body: d.body, source: d.source, extra: d))
    }

    func saveDraft() {
        guard let d = draft else { return }
        if d.title.jsTrim.isEmpty { say(t("editor.needTitle")); return }
        if d.body.jsTrim.isEmpty { say(t("editor.needBody")); return }
        let prev = d.id.flatMap { id in songs.first { $0.id == id } }
        var song: Song
        if var p = prev {
            p.title = d.title.jsTrim; p.artist = d.artist.jsTrim; p.body = SongText.fixChordNames(d.body)
            p.key = d.key.jsTrim.isEmpty ? nil : d.key.jsTrim; p.source = d.source; p.ts = Repo.now()
            song = p
        } else {
            var sd = d.extra ?? SongDraft()
            sd.title = d.title.jsTrim; sd.artist = d.artist.jsTrim; sd.body = d.body
            sd.key = d.key.jsTrim.isEmpty ? nil : d.key.jsTrim; sd.source = d.source
            song = Repo.make(sd, id: d.id)
        }
        do {
            try need().appendMessage(Repo.songs, Repo.entry(song))
            wrote()
            upsert(song)
            draft = nil
            open(song.id)
            say(t("editor.saved"))
        } catch { print("songbook: save draft failed:", error); say(errorText(error)) }
    }

    func delete(_ id: String) {
        do {
            try need().removeMessage(Repo.songs, id: id)
            wrote()
            songs.removeAll { $0.id == id }
            currentId = nil
            screen = .library
            say(t("song.removed"))
        } catch { say(errorText(error)) }
    }

    /// Files from the picker: many songs, ONE write to the store.
    func importFiles(_ urls: [URL]) {
        do {
            var files: [(name: String, data: Data)] = []
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                files.append((u.lastPathComponent, try Data(contentsOf: u)))
            }
            let r = try Importers.readFiles(files)
            if r.drafts.isEmpty { say(t("importer.nothing")); return }
            let made = r.drafts.map { Repo.make($0) }
            try need().change { $0.merge([Repo.songs: made.map(Repo.entry)]) }
            wrote()
            for s in made { upsert(s) }
            say(t("importer.done", ["count": made.count]) + (r.skipped.isEmpty ? "" : " " + t("importer.skipped", ["count": r.skipped.count])))
        } catch {
            print("songbook: import failed:", error)
            say(t("importer.failed", ["message": "\(error)"]))
        }
    }

    /// Saves the song page's pending changes (the «Save» button).
    func saveChanges(_ id: String, _ c: SongChanges) {
        if c.isEmpty { return }
        patch(id) { s in
            if let v = c.transpose { s.transpose = v }
            if let v = c.speed { s.speed = v }
            if let v = c.shapes { s.shapes = v }
        }
    }

    /// The star of a song: saved at once. What is starred goes at the end of the «★» order.
    func toggleStar(_ id: String) {
        guard let s = songs.first(where: { $0.id == id }) else { return }
        if !s.star && !starOrder.contains(id) { reorderList(Self.starred, starredSongs().map(\.id) + [id]) }
        patch(id) { $0.star.toggle() }
    }

    /// This device's view prefs: written at once, never to the store.
    func setView(_ f: (inout ViewPrefs) -> Void) {
        f(&view)
        view.save()
        applyAwake()
    }

    /// The screen does not turn off while a song scrolls, or ever if «keep screen on» is set.
    func applyAwake() { UIApplication.shared.isIdleTimerDisabled = scrolling || view.keepAwake }
}


extension AppModel {
    /// This device's view prefs. `-resetView` (debug builds only, the UI tests) starts from the
    /// defaults, so one test's «Auto» or font size does not reach the next.
    static func firstView() -> ViewPrefs {
        #if DEBUG
        if CommandLine.arguments.contains("-resetView") { UserDefaults.standard.removeObject(forKey: "songbook.view") }
        #endif
        return ViewPrefs.load()
    }
}

// MARK: - Lists and the library order (the PWA's src/state.js)

extension AppModel {
    static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }

    static func sorted(_ l: [SongList]) -> [SongList] {
        l.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var currentList: SongList? { lists.first { $0.id == listFilter } }

    /// A song's folded texts: for the search and for the sort.
    struct SearchKey {
        let title: String, artist: String, body: String, ts: Int64
        /// Title + artist + lyrics, folded, as UTF-8 bytes: searched with memmem (String.contains
        /// goes through Foundation and took 16 ms for 300 songs on each key typed).
        let text: [UInt8]
        let byTitle: String
        let byArtist: String
    }

    /// The folded texts of a song, from the cache while the song is the same.
    func searchKey(_ s: Song) -> SearchKey {
        if let k = searchKeys[s.id], k.ts == s.ts, k.title == s.title, k.artist == s.artist, k.body == s.body { return k }
        let k = SearchKey(title: s.title, artist: s.artist, body: s.body, ts: s.ts,
                          text: Array((Self.fold("\(s.title) \(s.artist)") + "\n" + Self.fold(s.body)).utf8),
                          byTitle: Self.fold(s.title),
                          byArtist: Self.fold("\(s.artist.isEmpty ? "~" : s.artist) \(s.title)"))
        searchKeys[s.id] = k
        return k
    }

    /// Splits what the lists thread holds: your lists, and the order of «★».
    func setLists(_ all: [SongList]) {
        starOrder = all.first { $0.id == Self.starred }?.order ?? []
        lists = Self.sorted(all.filter { $0.id != Self.starred })
    }

    /// The songs of a list in its order; those not in the order go last, by title.
    func songs(of list: SongList) -> [Song] {
        inOrder(songs.filter { $0.lists?.contains(list.id) == true }, list.order)
    }

    /// The starred songs, in the order of «★».
    func starredSongs() -> [Song] { inOrder(songs.filter(\.star), starOrder) }

    /// In the saved order; the ones not in it go last, by title.
    private func inOrder(_ picked: [Song], _ order: [String]) -> [Song] {
        var pos: [String: Int] = [:]
        for (i, id) in order.enumerated() where pos[id] == nil { pos[id] = i }
        var rows: [(s: Song, p: Int, k: String)] = []
        for song in picked {
            rows.append((s: song, p: pos[song.id] ?? Int.max, k: searchKey(song).byTitle))
        }
        rows.sort { a, b in
            if a.p != b.p { return a.p < b.p }
            return a.k.localizedCompare(b.k) == .orderedAscending
        }
        return rows.map { $0.s }
    }

    /// Recomputes `visible`. Called when the songs, the lists or a filter change.
    func refreshVisible() {
        let ids = Set(songs.map(\.id))
        if searchKeys.count > ids.count { searchKeys = searchKeys.filter { ids.contains($0.key) } }
        let v = visibleSongs(ignoreQuery: false, computing: true)
        // Assigned without comparing: what called this already changed something the views show,
        // and comparing 300 songs field by field costs more than the redraw it would save.
        visible = v
    }

    /// The songs as the library shows them: the chosen list (in its order), the text searched and
    /// the chosen sort. The library and «previous / next» inside a song use it.
    func visibleSongs(ignoreQuery: Bool = false, computing: Bool = false) -> [Song] {
        if !ignoreQuery && !computing { return visible }
        let q = Array((ignoreQuery ? "" : Self.fold(filter.jsTrim)).utf8)
        let matching: ([Song]) -> [Song] = { rows in
            q.isEmpty ? rows : rows.filter { Self.contains(self.searchKey($0).text, q) }
        }
        if listFilter == Self.starred { return matching(starredSongs()) }
        if let l = currentList { return matching(songs(of: l)) }
        return matching(sortedSongs(sort))
    }

    /// Does `hay` contain `needle`? Bytes of folded UTF-8: a match of bytes is a match of text.
    nonisolated static func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        if needle.isEmpty { return true }
        if needle.count > hay.count { return false }
        return hay.withUnsafeBytes { h in needle.withUnsafeBytes { n in memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil } }
    }

    /// Every song in one sort (cached until the songs change).
    private func sortedSongs(_ sort: Sort) -> [Song] {
        if let done = sortedAll[sort] { return done }
        let byArtist = sort == .artist
        var keyed: [(s: Song, k: String)] = []
        for song in songs {
            let k = searchKey(song)
            keyed.append((s: song, k: byArtist ? k.byArtist : k.byTitle))
        }
        keyed.sort { a, b in a.k.localizedCompare(b.k) == .orderedAscending }
        let out = keyed.map { $0.s }
        sortedAll[sort] = out
        return out
    }

    /// The previous and next song in the library order.
    func neighbours(_ id: String) -> (prev: Song?, next: Song?, pos: Int, total: Int) {
        var rows = visible
        if !rows.contains(where: { $0.id == id }) { rows = visibleSongs(ignoreQuery: true) }
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return (nil, nil, 0, rows.count) }
        return (i > 0 ? rows[i - 1] : nil, i < rows.count - 1 ? rows[i + 1] : nil, i + 1, rows.count)
    }

    /// The list being browsed (the library's filter) and where the song is in it:
    /// «Misa · 2 de 5», «★ Con estrella · 1 de 3», «Todas tus canciones · 3 de 12».
    func browsing(_ id: String) -> String {
        let name: String
        if listFilter == Self.starred { name = "★ " + t("library.byStar") }
        else { name = lists.first { $0.id == listFilter }?.name ?? t("song.allSongs") }
        let nb = neighbours(id)
        return nb.pos > 0 ? t("song.inList", ["name": name, "pos": nb.pos, "total": nb.total]) : name
    }

    private func saveList(_ l: SongList) throws -> SongList {
        var l = l
        l.ts = Repo.now()
        guard let s = storeForLists else { throw SongbookError(description: "songbook: not booted", code: "not-booted") }
        try s.appendMessage(Repo.lists, Repo.listEntry(l))
        listsWrote()
        return l
    }

    /// Creates a list and returns it; if one with that name exists, returns that one.
    @discardableResult
    func createList(_ name: String) -> SongList? {
        let n = name.jsTrim
        if n.isEmpty { return nil }
        if let same = lists.first(where: { $0.name.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return same }
        do {
            let now = Repo.now()
            let l = try saveList(SongList(id: UUID().uuidString.lowercased(), name: n, order: [], created: now, ts: now))
            lists = Self.sorted(lists + [l])
            return l
        } catch { print("songbook: create list failed:", error); say(errorText(error)); return nil }
    }

    /// Puts a song in a list or takes it out. What is added goes at the end of the list's order.
    func toggleSongList(_ songId: String, _ listId: String) {
        guard let s = songs.first(where: { $0.id == songId }) else { return }
        let cur = s.lists ?? []
        let adding = !cur.contains(listId)
        if adding, let l = lists.first(where: { $0.id == listId }), !l.order.contains(songId) {
            reorderList(listId, songs(of: l).map(\.id) + [songId])
        }
        let next = adding ? cur + [listId] : cur.filter { $0 != listId }
        patch(songId) { $0.lists = next.isEmpty ? nil : next }
    }

    /// Saves a list's order (or that of «★»).
    func reorderList(_ listId: String, _ songIds: [String]) {
        if listId == Self.starred {
            let now = Repo.now()
            do {
                _ = try saveList(SongList(id: Self.starred, name: "★", order: songIds, created: now, ts: now))
                starOrder = songIds
            } catch { print("songbook: reorder starred failed:", error); say(errorText(error)) }
            return
        }
        guard var l = lists.first(where: { $0.id == listId }) else { return }
        l.order = songIds
        do {
            let saved = try saveList(l)
            lists = Self.sorted(lists.map { $0.id == listId ? saved : $0 })
        } catch { print("songbook: reorder list failed:", error); say(errorText(error)) }
    }

    /// Deletes a list (the songs stay; they are only taken out of it).
    func deleteList(_ id: String) {
        do {
            guard let s = storeForLists else { return }
            try s.removeMessage(Repo.lists, id: id)
            listsWrote()
            lists.removeAll { $0.id == id }
            if listFilter == id { listFilter = nil }
            for song in songs where song.lists?.contains(id) == true {
                let next = (song.lists ?? []).filter { $0 != id }
                patch(song.id) { $0.lists = next.isEmpty ? nil : next }
            }
            say(t("lists.deleted"))
        } catch { print("songbook: delete list failed:", error); say(errorText(error)) }
    }
}

/// What the song page changed and is not saved yet: shown at once, written with «Save». A value
/// set back to the saved one is removed (see `SongSession`).
struct SongChanges: Equatable {
    var transpose: Int?
    var speed: Int?
    var shapes: [String: String]?

    var isEmpty: Bool { transpose == nil && speed == nil && shapes == nil }
}

// MARK: «Compartir cerca» (docs/compartir.md)

extension AppModel {
    /// What «Compartir cerca» sends: the song, or what the library shows with its filter (a list
    /// with its order, «★» as loose songs, or everything with every list).
    func shareScope(_ songId: String?) -> ShareScope {
        if let songId {
            let s = songs.first { $0.id == songId }
            return ShareScope(kind: .song, name: s?.title ?? "", songs: s.map { [$0] } ?? [], lists: [])
        }
        let picked = visibleSongs(ignoreQuery: true)
        if listFilter == Self.starred { return ShareScope(kind: .starred, name: "", songs: picked, lists: []) }
        if var l = currentList {
            l.order = picked.map(\.id)
            return ShareScope(kind: .list, name: l.name, songs: picked, lists: [l])
        }
        return ShareScope(kind: .all, name: "", songs: picked, lists: lists)
    }

    /// The songs ticked in the library: loose, without lists.
    func shareScope(songIds: [String]) -> ShareScope {
        let set = Set(songIds)
        return ShareScope(kind: .selection, name: "", songs: songs.filter { set.contains($0.id) }, lists: [])
    }

    /// MERGES what was received (`Share.merge`): only adds, never deletes or changes what is yours.
    func acceptShare(_ incoming: JSON) throws -> (added: Int, skipped: Int) {
        let st = try need()
        let r = Share.merge(localSongs: songs.map(Repo.entry), localLists: lists.map(Repo.listEntry), incoming: incoming,
                            newId: { UUID().uuidString.lowercased() }, now: Repo.now())
        var added = 0
        for e in r.addSongs {
            guard let song = Repo.song(e) else { continue }
            try st.appendMessage(Repo.songs, Repo.entry(song))
            upsert(song)
            added += 1
        }
        var next = lists
        for e in r.addLists + r.updateLists {
            guard let l = Repo.list(e) else { continue }
            let saved = try saveList(l)
            next = next.filter { $0.id != saved.id } + [saved]
        }
        lists = Self.sorted(next)
        for p in r.patchSongs {
            guard let id = p["id"]?.string else { continue }
            let ids = p["lists"]?.array?.compactMap(\.string) ?? []
            patch(id) { $0.lists = ids.isEmpty ? nil : ids }
        }
        wrote()
        return (added, r.skipped)
    }
}

// MARK: Several at once (the songs ticked in the library)

extension AppModel {
    func toggleSelected(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    /// Ticks every one shown, or none if they were all ticked already.
    func selectAll(_ ids: [String]) {
        if !ids.isEmpty && ids.allSatisfy({ selected.contains($0) }) { selected.removeAll() } else { selected = Set(ids) }
    }

    /// The ticked songs that still exist, in library order.
    var selectedSongs: [Song] { songs.filter { selected.contains($0.id) } }

    /// Puts the ticked songs in a list: those already in it stay where they were, the rest go at the end.
    func addSongsToList(_ ids: [String], _ listId: String) {
        guard let l = lists.first(where: { $0.id == listId }) else { return }
        let add = ids.filter { id in songs.first { $0.id == id }.map { !($0.lists ?? []).contains(listId) } ?? false }
        if add.isEmpty { return }
        reorderList(listId, songs(of: l).map(\.id) + add)
        for id in add { patch(id) { $0.lists = ($0.lists ?? []) + [listId] } }
        say(t("bulk.added", ["count": add.count, "name": l.name]))
    }

    /// Takes the ticked songs out of a list (they stay in the library).
    func removeSongsFromList(_ ids: [String], _ listId: String) {
        let name = lists.first { $0.id == listId }?.name ?? ""
        var n = 0
        for id in ids {
            guard let s = songs.first(where: { $0.id == id }), (s.lists ?? []).contains(listId) else { continue }
            let next = (s.lists ?? []).filter { $0 != listId }
            patch(id) { $0.lists = next.isEmpty ? nil : next }
            n += 1
        }
        if n > 0 { say(t("bulk.removedFrom", ["count": n, "name": name])) }
    }

    /// Deletes the ticked songs from the library.
    func deleteSongs(_ ids: [String]) {
        var gone = Set<String>()
        do {
            let st = try need()
            for id in ids { try st.removeMessage(Repo.songs, id: id); gone.insert(id) }
        } catch { print("songbook: bulk delete failed:", error); say(errorText(error)) }
        if gone.isEmpty { return }
        wrote()
        songs.removeAll { gone.contains($0.id) }
        selected.subtract(gone)
        say(t("bulk.deleted", ["count": gone.count]))
    }
}
