import DotrinoNative
import DotrinoNativeUI
import Foundation

/// The songbook and what the screens show, on the main thread: the same state and actions as
/// the PWA's src/state.js. The store is THIS account's (`songbook-<pid>`); when the phone is
/// paired, the backup in the vault carries `songbook.songs` to the PWA and the other devices.
@MainActor
final class AppModel: ObservableObject {
    enum Screen: Equatable { case library, song, edit, web }
    /// How the library is sorted; `star` = starred first, then by title.
    enum Sort: Equatable { case title, artist, star }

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
    @Published var songs: [Song] = []
    @Published var prefs = Prefs()
    /// Font size and diagrams of THIS device (not synced).
    @Published var view = ViewPrefs.load()
    @Published var screen: Screen = .library
    @Published var currentId: String?
    @Published var draft: Draft?
    @Published var toast: String?
    @Published var filter = ""
    @Published var sort: Sort = .title
    @Published var webQuery = ""
    @Published var topbarProfile: DotrinoTopbarProfile?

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
                let s = try DotrinoStore(app: "songbook-demo")
                store = s
                if try s.listThread(Repo.songs).isEmpty {
                    var d = SongDraft()
                    d.title = "Canción de prueba"; d.artist = "Grupo de ejemplo"; d.speed = 4
                    d.body = "[Intro]\nC  G  Am  F\n\n[Verso]\nC              G\nEsta es una letra de prueba\nAm                 F\npara ver los acordes encima\nC          G/B        Am\nde cada sílaba que se canta\n\n{c: Coro}\nLa [F]vida va [G]sonando en [C]Do\nY [Am]vuelve a [Dm7]empezar [G7]otra vez"
                    try s.appendMessage(Repo.songs, Repo.entry(Repo.make(d, id: "demo")))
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
            if p.vault != nil { backup = VaultBackup(profile: p, store: s, owns: { $0 == Repo.songs }) }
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
        store = nil; backup = nil; booted = false; noProfile = false; problem = nil
        songs = []; currentId = nil; draft = nil; screen = .library; topbarProfile = nil
        await boot()
    }

    private func reload() throws {
        guard let s = store else { return }
        songs = try s.listThread(Repo.songs).compactMap(Repo.song)
        prefs = Repo.prefs(try s.listThread(Repo.prefs))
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

    /// Saves the song page's pending changes (the «Save» button). Instruments that changed also
    /// become the default for the songs that have none.
    func saveChanges(_ id: String, _ c: SongChanges) {
        if c.isEmpty { return }
        patch(id) { s in
            if let v = c.transpose { s.transpose = v }
            if let v = c.speed { s.speed = v }
            if let v = c.instruments { s.instruments = v }
            if let v = c.shapes { s.shapes = v }
        }
        if let i = c.instruments { setPrefs { $0.instruments = i } }
    }

    /// The star of a song in the library: saved at once.
    func toggleStar(_ id: String) { patch(id) { $0.star.toggle() } }

    func setPrefs(_ f: (inout Prefs) -> Void) {
        f(&prefs)
        do { try need().appendMessage(Repo.prefs, Repo.entry(prefs)) } catch { print("songbook: prefs failed:", error) }
    }

    /// This device's view prefs: written at once, never to the store.
    func setView(_ f: (inout ViewPrefs) -> Void) {
        f(&view)
        view.save()
    }
}

/// What the song page changed and is not saved yet: shown at once, written with «Save». A value
/// set back to the saved one is removed (see `SongSession`).
struct SongChanges: Equatable {
    var transpose: Int?
    var speed: Int?
    var instruments: [String]?
    var shapes: [String: String]?

    var isEmpty: Bool { transpose == nil && speed == nil && instruments == nil && shapes == nil }
}
