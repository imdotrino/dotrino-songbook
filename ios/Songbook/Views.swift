import DotrinoNative
import DotrinoNativeUI
import SwiftUI
import UniformTypeIdentifiers

/// The app, the same screens as the PWA: the library, a song, the editor and the web search.
/// SwiftUI, no WebView (CONVENCIONES §16.2).
struct RootView: View {
    @StateObject private var m = AppModel()
    @ObservedObject private var lang = DotrinoLang.shared
    @Environment(\.scenePhase) private var scene
    /// Creating or adopting the first profile, inside the app (DotrinoWebSheet).
    @State private var profileWeb: URL?

    var body: some View {
        VStack(spacing: 0) {
            DotrinoTopbar(repo: "imdotrino/dotrino-songbook", brand: .init(name: t("app"), image: Image("Brand")),
                          profile: m.topbarProfile, onProfileChanged: { Task { await m.reboot() } }) { EmptyView() }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.bg.ignoresSafeArea())
        .onAppear { m.applyAwake() }
        .task { await m.boot() }
        .onChange(of: scene) { phase in if phase == .active { m.syncSoon(0) } }
        .sheet(isPresented: $m.tuner) { TunerSheet(instrument: m.view.instruments.first ?? "guitar") }
        .sheet(item: $m.share) { mode in ShareSheet(mode: mode, bluetooth: m.bluetooth).environmentObject(m) }
        .fullScreenCover(isPresented: Binding(get: { profileWeb != nil }, set: { if !$0 { profileWeb = nil } })) {
            if let u = profileWeb { DotrinoWebSheet(url: u) { profileWeb = nil; Task { await m.reboot() } } }
        }
        .overlay(alignment: .top) {
            if let msg = m.toast {
                Text(msg).font(.subheadline).foregroundColor(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Palette.text.opacity(0.92))).padding(.top, 64).padding(.horizontal, 16)
                    .accessibilityIdentifier("toast")
                    .task(id: msg) { try? await Task.sleep(nanoseconds: 3_500_000_000); if m.toast == msg { m.toast = nil } }
            }
        }
        .id(lang.code)
    }

    @ViewBuilder private var content: some View {
        if let p = m.problem {
            VStack(spacing: 18) {
                Text(p).foregroundColor(Palette.muted).multilineTextAlignment(.center).accessibilityIdentifier("boot-error")
                if m.noProfile {
                    Button(t("native.createProfile")) { profileWeb = DotrinoTopbarURLs.create }.buttonStyle(Pill(filled: true))
                    Button(t("native.adoptProfile")) { profileWeb = DotrinoTopbarURLs.adopt }.buttonStyle(Pill())
                }
                Button(t("boot.retry")) { Task { await m.reboot() } }.buttonStyle(Pill(filled: !m.noProfile)).accessibilityIdentifier("boot-retry")
            }.padding(32)
        } else if !m.booted {
            VStack(spacing: 12) { ProgressView(); Text(t("boot.loading")).foregroundColor(Palette.muted) }
        } else {
            switch m.screen {
            case .library: LibraryView(m: m)
            case .song: if m.current != nil { SongScreen(m: m).id(m.currentId) } else { LibraryView(m: m) }
            case .edit: EditorView(m: m)
            case .web: WebSearchView(m: m)
            }
        }
    }
}

/// A pill: the «Cool & Cozy» button. `filled` = the main action.
struct Pill: ButtonStyle {
    var filled = false
    var color = Palette.accent
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(small ? .subheadline.weight(.bold) : .body.weight(.bold))
            .foregroundColor(filled ? Palette.onAccent : Palette.text)
            .padding(.horizontal, small ? 14 : 18).padding(.vertical, small ? 8 : 11)
            .background(Capsule().fill(filled ? color : Palette.card))
            .overlay(Capsule().stroke(filled ? Color.clear : Palette.line2))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A round icon button (−, +, A−…).
struct RoundButton: View {
    let label: String
    let help: String
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.body.weight(.bold)).foregroundColor(Palette.accent)
                .frame(minWidth: 40, minHeight: 40).padding(.horizontal, label.count > 1 ? 4 : 0)
                .background(Capsule().fill(Palette.card)).overlay(Capsule().stroke(Palette.line))
        }
        .buttonStyle(.plain).accessibilityLabel(help).accessibilityIdentifier(id)
    }
}

/// The screen's own back row: «‹ Back to your songs».
struct BackRow: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("‹").font(.system(size: 28)).padding(.bottom, 3)
                Text(t("native.back")).font(.subheadline.weight(.semibold))
            }.foregroundColor(Palette.accent)
        }.buttonStyle(.plain).accessibilityIdentifier("back")
    }
}

func field(_ title: String, _ text: Binding<String>, id: String) -> some View {
    TextField(title, text: text).textFieldStyle(.plain).autocorrectionDisabled()
        .padding(12).background(RoundedRectangle(cornerRadius: 14).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line2)).accessibilityIdentifier(id)
}

// MARK: - Library

struct LibraryView: View {
    @ObservedObject var m: AppModel
    @State private var picking = false

    /// The star when it is on (the PWA's #e0a800).
    static let gold = Color(hex: 0xE0A800)

    @State private var confirmingList = false
    @State private var confirmingBulk = false
    @State private var naming = false
    @State private var newListName = ""
    /// While a row is dragged by its handle: the ids in their new order (nil = from the model).
    @State private var order: [String]?
    @State private var dragId: String?
    @State private var dragFrom = 0
    /// The height of a row plus the gap: how far a finger moves to pass one song.
    @State private var rowStep: CGFloat = 62

    private var list: [Song] { m.visible }

    /// A list or «★», no text searched and something to move: each row has its handle.
    private var canOrder: Bool { m.listFilter != nil && m.filter.jsTrim.isEmpty && list.count > 1 }

    var body: some View {
        library
        .onChange(of: m.listFilter) { _ in order = nil; dragId = nil }
        .confirmationDialog(t("lists.deleteTitle", ["name": m.currentList?.name ?? ""]), isPresented: $confirmingList, titleVisibility: .visible) {
            Button(t("lists.deleteConfirm"), role: .destructive) { if let l = m.currentList { m.deleteList(l.id) } }.accessibilityIdentifier("list-delete-confirm")
            Button(t("song.cancel"), role: .cancel) {}
        } message: { Text(t("lists.deleteBody")) }
        .confirmationDialog(t("bulk.deleteTitle", ["count": m.selectedSongs.count]), isPresented: $confirmingBulk, titleVisibility: .visible) {
            Button(t("bulk.deleteConfirm"), role: .destructive) { m.deleteSongs(m.selectedSongs.map(\.id)) }.accessibilityIdentifier("bulk-delete-confirm")
            Button(t("song.cancel"), role: .cancel) {}
        } message: { Text(t("bulk.deleteBody")) }
        .alert(t("bulk.addToList"), isPresented: $naming) {
            TextField(t("lists.newPlaceholder"), text: $newListName).accessibilityIdentifier("bulk-new-name")
            Button(t("lists.add")) {
                if let l = m.createList(newListName) { m.addSongsToList(m.selectedSongs.map(\.id), l.id) }
                newListName = ""
            }.accessibilityIdentifier("bulk-new-add")
            Button(t("song.cancel"), role: .cancel) { newListName = "" }
        }
    }

    /// «Tick all» (the ones shown) and, with some ticked, what can be done with all of them at once.
    @ViewBuilder private func bulkBar(_ rows: [Song]) -> some View {
        if !rows.isEmpty {
            let ids = rows.map(\.id)
            let ticked = m.selectedSongs
            let all = ids.allSatisfy { m.selected.contains($0) }
            let some = !all && ids.contains { m.selected.contains($0) }
            FlowLayout(spacing: 6, lineSpacing: 6) {
                Button { m.selectAll(ids) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: all ? "checkmark.square.fill" : some ? "minus.square.fill" : "square")
                            .font(.system(size: 20)).foregroundColor(all || some ? Palette.accent : Palette.muted)
                        Text(ticked.isEmpty ? t("bulk.selectAll") : t("bulk.selected", ["count": ticked.count]))
                            .font(.subheadline).foregroundColor(Palette.muted)
                    }.frame(minHeight: 36).padding(.horizontal, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("select-all")
                .accessibilityValue(all ? "1" : some ? "mixed" : "0")
                if !ticked.isEmpty {
                    Button(t("bulk.share")) { m.share = .sendSongs(ticked.map(\.id)) }.buttonStyle(Pill(small: true)).accessibilityIdentifier("bulk-share")
                    Menu {
                        ForEach(m.lists) { l in
                            Button(l.name) { m.addSongsToList(ticked.map(\.id), l.id) }.accessibilityIdentifier("bulk-add-\(l.name)")
                        }
                        Button(t("lists.newPlaceholder") + "…") { naming = true }.accessibilityIdentifier("bulk-new")
                    } label: { Text(t("bulk.addToList")) }
                    .buttonStyle(Pill(small: true)).accessibilityIdentifier("bulk-add")
                    let inLists = m.lists.filter { l in ticked.contains { ($0.lists ?? []).contains(l.id) } }
                    Menu {
                        if inLists.isEmpty { Text(t("bulk.noLists")) }
                        ForEach(inLists) { l in
                            Button(l.name) { m.removeSongsFromList(ticked.map(\.id), l.id) }.accessibilityIdentifier("bulk-remove-\(l.name)")
                        }
                    } label: { Text(t("bulk.removeFromList")) }
                    .buttonStyle(Pill(small: true)).accessibilityIdentifier("bulk-remove")
                    Button(t("bulk.delete")) { confirmingBulk = true }.buttonStyle(Pill(color: .red, small: true)).foregroundColor(.red).accessibilityIdentifier("bulk-delete")
                    Button(t("bulk.clear")) { m.selected.removeAll() }.buttonStyle(Pill(small: true)).accessibilityIdentifier("bulk-clear")
                }
            }.accessibilityElement(children: .contain).accessibilityIdentifier("bulk")
        }
    }

    /// «All», «★» and one chip per list; with a list chosen, «Delete this list».
    @ViewBuilder private var listChips: some View {
        if !m.songs.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                sortChip(t("lists.all"), on: m.listFilter == nil) { m.listFilter = nil }.accessibilityIdentifier("list-filter-all")
                sortChip("★ " + t("library.byStar"), on: m.listFilter == AppModel.starred) { m.listFilter = AppModel.starred }.accessibilityIdentifier("list-filter-starred")
                ForEach(m.lists) { l in
                    sortChip(l.name, on: m.listFilter == l.id) { m.listFilter = l.id }.accessibilityIdentifier("list-filter-\(l.name)")
                }
                if m.currentList != nil {
                    sortChip(t("lists.delete"), on: false) { confirmingList = true }.accessibilityIdentifier("list-delete")
                }
            }.accessibilityElement(children: .contain).accessibilityIdentifier("list-filter")
        }
    }

    private var library: some View {
        let ordered = canOrder
        let rows: [Song] = order.map { ids in
            let byId = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return ids.compactMap { byId[$0] }
        } ?? list
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                searchField(t("library.filter"), $m.filter, id: "library-filter")
                HStack(spacing: 8) {
                    Button(t("library.new")) { m.startEdit() }.buttonStyle(Pill(filled: true, small: true)).accessibilityIdentifier("song-new")
                    Button(t("library.import")) { picking = true }.buttonStyle(Pill(small: true)).accessibilityIdentifier("song-import")
                    Button(t("library.web")) { m.webQuery = m.filter.jsTrim; m.screen = .web }.buttonStyle(Pill(small: true)).accessibilityIdentifier("web-search")
                }
                HStack(spacing: 8) {
                    Button(t("tuner.open")) { m.tuner = true }.buttonStyle(Pill(small: true)).accessibilityIdentifier("open-tuner")
                    Button(t("share.receive")) { m.share = .receive }.buttonStyle(Pill(small: true)).accessibilityIdentifier("share-receive")
                    if !m.songs.isEmpty {
                        Button(t(m.listFilter == nil ? "share.shareAll" : "share.shareList")) { m.share = .send(songId: nil) }
                            .buttonStyle(Pill(small: true)).accessibilityIdentifier("share-nearby")
                    }
                }
                if !m.songs.isEmpty {
                    let count = Text(t("library.count", ["count": rows.count])).font(.footnote).foregroundColor(Palette.muted)
                    if m.listFilter != nil {
                        // A list (or «★») goes in its own order: no sort chips.
                        count.padding(.top, 6)
                    } else {
                        // One row when it fits; on a narrow phone the count goes above the sort chips.
                        ViewThatFits(in: .horizontal) {
                            HStack { count; Spacer(); sortChips }
                            VStack(alignment: .leading, spacing: 6) { count; HStack(spacing: 6) { sortChips } }
                        }.padding(.top, 6)
                    }
                }
                listChips
                bulkBar(rows)
                if ordered { Text(t("lists.orderHint")).font(.footnote).foregroundColor(Palette.muted) }
                if m.songs.isEmpty {
                    Text(t("library.empty")).foregroundColor(Palette.muted).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.top, 40).padding(.horizontal, 16).accessibilityIdentifier("library-empty")
                } else if rows.isEmpty {
                    Text(t("library.none")).foregroundColor(Palette.muted).frame(maxWidth: .infinity).padding(.top, 40)
                }
                ForEach(rows) { s in
                    ZStack(alignment: .leading) {
                    ZStack(alignment: .trailing) {
                        Button { m.open(s.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.body.bold()).foregroundColor(Palette.text).lineLimit(1)
                                Text(s.artist.isEmpty ? t("library.noArtist") : s.artist).font(.subheadline).foregroundColor(Palette.muted).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, ordered ? 92 : 48).padding(.trailing, 88).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 14).fill(m.selected.contains(s.id) ? Palette.accentSoft : Palette.card))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(dragId == s.id || m.selected.contains(s.id) ? Palette.accent : Palette.line, lineWidth: dragId == s.id ? 2 : 1))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("song-item")
                        HStack(spacing: 0) {
                        ListPicker(m: m, songId: s.id, songLists: s.lists)
                        // The star: saved at once, no «Save».
                        Button { m.toggleStar(s.id) } label: {
                            Text(s.star ? "★" : "☆").font(.system(size: 22)).foregroundColor(s.star ? Self.gold : Palette.muted)
                                .frame(width: 40, height: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.trailing, 4)
                        .accessibilityLabel(t("library.star")).accessibilityAddTraits(s.star ? .isSelected : [])
                        .accessibilityIdentifier("song-star")
                        }
                    }
                    HStack(spacing: 0) {
                        tick(s)
                        if ordered { handle(s, rows) }
                    }
                    }
                    .background(GeometryReader { g in Color.clear.onAppear { rowStep = g.size.height + 8 } })
                }
            }.padding(14)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip, .text, .data], allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls): if !urls.isEmpty { m.importFiles(urls) }
            case .failure(let e): m.say(t("importer.failed", ["message": "\(e.localizedDescription)"]))
            }
        }
    }

    @ViewBuilder private var sortChips: some View {
        sortChip(t("library.byTitle"), on: m.sort == .title) { m.sort = .title }.accessibilityIdentifier("sort-title")
        sortChip(t("library.byArtist"), on: m.sort == .artist) { m.sort = .artist }.accessibilityIdentifier("sort-artist")
    }

    /// The row's box: ticks it to do something with several songs at once.
    private func tick(_ s: Song) -> some View {
        let on = m.selected.contains(s.id)
        return Button { m.toggleSelected(s.id) } label: {
            Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 20))
                .foregroundColor(on ? Palette.accent : Palette.muted)
                .frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.leading, 4)
        .accessibilityLabel(t("bulk.select", ["title": s.title])).accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("song-tick")
    }

    /// The handle of a row in a list: dragged straight away (no «Reorder» mode); with VoiceOver,
    /// «move up / move down». The new order is saved when the finger lifts.
    private func handle(_ s: Song, _ rows: [Song]) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 18, weight: .semibold)).foregroundColor(Palette.muted)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card2))
            .padding(.leading, 6)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { g in
                    if dragId == nil {
                        let ids = rows.map(\.id)
                        order = ids; dragId = s.id; dragFrom = ids.firstIndex(of: s.id) ?? 0
                    }
                    guard var ids = order, let id = dragId, let at = ids.firstIndex(of: id) else { return }
                    let to = max(0, min(ids.count - 1, dragFrom + Int((g.translation.height / rowStep).rounded())))
                    if to != at { ids.remove(at: at); ids.insert(id, at: to); order = ids }
                }
                .onEnded { _ in saveOrder() })
            .accessibilityElement()
            .accessibilityLabel(t("lists.dragHandle", ["title": s.title]))
            .accessibilityIdentifier("list-handle")
            .accessibilityAction(named: Text("↑")) { step(s.id, rows, -1) }
            .accessibilityAction(named: Text("↓")) { step(s.id, rows, 1) }
    }

    private func step(_ id: String, _ rows: [Song], _ d: Int) {
        var ids = rows.map(\.id)
        guard let at = ids.firstIndex(of: id) else { return }
        let to = at + d
        guard to >= 0, to < ids.count else { return }
        ids.remove(at: at); ids.insert(id, at: to)
        order = ids
        saveOrder()
    }

    private func saveOrder() {
        if let ids = order, let f = m.listFilter { m.reorderList(f, ids) }
        order = nil; dragId = nil
    }

    private func sortChip(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.footnote).foregroundColor(on ? Palette.accent : Palette.muted)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(on ? Palette.accentSoft : Color.clear))
                .overlay(Capsule().stroke(on ? Palette.accent : Palette.line))
        }.buttonStyle(.plain)
    }
}

// MARK: - Editor

struct EditorView: View {
    @ObservedObject var m: AppModel

    var body: some View {
        if m.draft != nil {
            let d = Binding(get: { m.draft ?? AppModel.Draft() }, set: { m.draft = $0 })
            VStack(alignment: .leading, spacing: 10) {
                BackRow { m.back() }
                if let src = m.draft?.source, m.draft?.id == nil {
                    let name = Sources.source(forUrl: src)?.name ?? URL(string: src)?.host ?? ""
                    if !name.isEmpty {
                        Text(t("editor.fromSource", ["source": name])).font(.footnote).foregroundColor(Palette.text)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.accentSoft))
                    }
                }
                field(t("editor.title"), d.title, id: "editor-title")
                HStack(spacing: 8) {
                    field(t("editor.artist"), d.artist, id: "editor-artist")
                    field(t("editor.key"), d.key, id: "editor-key").frame(width: 130)
                }
                ZStack(alignment: .topLeading) {
                    if m.draft?.body.isEmpty != false {
                        Text(t("editor.placeholder")).font(.system(size: 14)).foregroundColor(Palette.muted).padding(.horizontal, 17).padding(.vertical, 20)
                    }
                    TextEditor(text: d.body).font(.system(size: 14, design: .monospaced)).foregroundColor(Palette.text)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .scrollContentBackground(.hidden).padding(10)
                        .accessibilityLabel(t("editor.body")).accessibilityIdentifier("editor-body")
                }
                .background(RoundedRectangle(cornerRadius: 14).fill(Palette.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line2))
                HStack {
                    Spacer()
                    Button(t("editor.cancel")) { m.back() }.buttonStyle(Pill())
                    Button(t("editor.save")) { m.saveDraft() }.buttonStyle(Pill(filled: true)).accessibilityIdentifier("editor-save")
                }
            }.padding(14)
        }
    }
}

// MARK: - Web search

struct WebSearchView: View {
    @ObservedObject var m: AppModel
    struct Group: Identifiable { let id: String; let name: String; var busy = true; var hits: [Hit] = []; var error = "" }
    @State private var groups: [Group] = []
    @State private var opening = ""
    /// A site that refused the download (Cifra Club does): its page opens inside the app.
    @State private var refused: Hit?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                BackRow { m.back() }
                HStack(spacing: 8) {
                    searchField(t("web.placeholder"), $m.webQuery, id: "web-query") { groups = [] }.submitLabel(.search).onSubmit { Task { await search() } }
                    Button(t("web.search")) { Task { await search() } }.buttonStyle(Pill(filled: true)).accessibilityIdentifier("web-go")
                }
                Text(t("native.searchHint")).font(.footnote).foregroundColor(Palette.muted)
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g.name).font(.headline).foregroundColor(Palette.accent).padding(.top, 8)
                        if g.busy { Text(t("web.searching")).font(.footnote).foregroundColor(Palette.muted) }
                        else if !g.error.isEmpty { Text(g.error).font(.footnote).foregroundColor(Palette.muted) }
                        else if g.hits.isEmpty { Text(t("web.none")).font(.footnote).foregroundColor(Palette.muted) }
                        ForEach(g.hits) { h in
                            Button { Task { await open(h) } } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.title).font(.body.bold()).foregroundColor(Palette.text)
                                    Text(h.artist + (h.detail.isEmpty ? "" : " · " + h.detail)).font(.footnote).foregroundColor(Palette.muted)
                                    if opening == h.url { Text(t("web.opening")).font(.footnote).foregroundColor(Palette.accent) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.card))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
                            }.buttonStyle(.plain).disabled(!opening.isEmpty).accessibilityIdentifier("web-hit")
                        }
                    }
                }
            }.padding(14)
        }
        .task { if !m.webQuery.jsTrim.isEmpty && groups.isEmpty { await search() } }
        .fullScreenCover(item: $refused) { hit in
            SitePage(hit: hit, onClose: { refused = nil }) { song in
                refused = nil
                var d = SongDraft()
                d.title = song.title.isEmpty ? hit.title : song.title
                d.artist = song.artist.isEmpty ? hit.artist : song.artist
                d.key = song.key; d.body = song.body; d.source = song.url
                m.review(d)
            }
        }
    }

    private func search() async {
        let q = m.webQuery.jsTrim
        if q.isEmpty { return }
        groups = Sources.all.map { Group(id: $0.id, name: $0.name) }
        await withTaskGroup(of: (Int, [Hit], String).self) { tg in
            for (i, s) in Sources.all.enumerated() {
                tg.addTask {
                    do {
                        let page = try await Sources.fetch(s.searchUrl(q))
                        return (i, Array(try s.parseSearch(page.text).prefix(15)), "")
                    } catch {
                        print("songbook: search \(s.id):", error)
                        let code = (error as? Sources.FetchError).map { $0.status.map(String.init) ?? $0.code } ?? "?"
                        return (i, [], code)
                    }
                }
            }
            for await (i, hits, code) in tg where i < groups.count {
                groups[i].hits = hits; groups[i].error = code.isEmpty ? "" : t("web.failed", ["code": code]); groups[i].busy = false
            }
        }
    }

    private func open(_ hit: Hit) async {
        opening = hit.url
        defer { opening = "" }
        do {
            let page = try await Sources.fetch(hit.url)
            guard let song = Sources.parseAnyPage(page.text, page.url) else { m.say(t("web.cantRead")); return }
            var d = SongDraft()
            d.title = song.title.isEmpty ? hit.title : song.title
            d.artist = song.artist.isEmpty ? hit.artist : song.artist
            d.key = song.key; d.body = song.body; d.source = page.url
            m.review(d)
        } catch let e as Sources.FetchError where e.code == "http" {
            print("songbook: open \(hit.url):", e)
            refused = hit
        } catch { m.say(errorText(error)) }
    }
}

import WebKit

/// The page of a site that refused the download, as a browser shows it. Only content that is web and
/// lives on another site goes in a WebView (§16). «Bring this song» reads the page the user is looking
/// at, like the PWA extension's button: nothing is downloaded behind their back.
struct SitePage: View {
    let hit: Hit
    let onClose: () -> Void
    let onSong: (Fetched) -> Void
    @State private var web = WKWebView()
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(t("song.cancel")) { onClose() }.buttonStyle(Pill()).accessibilityIdentifier("page-close")
                Spacer()
            }.padding(.horizontal, 14).padding(.top, 10)
            Text(t("native.pageHint", ["source": Sources.source(forUrl: hit.url)?.name ?? (URL(string: hit.url)?.host ?? hit.url)]))
                .font(.footnote).foregroundColor(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.accentSoft))
                .padding(.horizontal, 14).padding(.vertical, 8)
            WebBox(web: web, url: hit.url)
            HStack {
                if failed { Text(t("web.cantRead")).font(.footnote).foregroundColor(Palette.muted) }
                Spacer()
                Button(t("native.bringPage")) { bring() }.buttonStyle(Pill(filled: true)).accessibilityIdentifier("bring-page")
            }.padding(14)
        }.background(Palette.bg.ignoresSafeArea())
    }

    private func bring() {
        web.evaluateJavaScript(SiteFilter.originalHTML) { result, _ in
            let html = result as? String ?? ""
            let at = web.url?.absoluteString ?? hit.url
            guard !html.isEmpty, let song = Sources.parseAnyPage(html, at) else {
                print("songbook: no song in page \(at) (\(html.count) chars)")
                failed = true
                return
            }
            onSong(song)
        }
    }
}

private struct WebBox: UIViewRepresentable {
    let web: WKWebView
    let url: String
    func makeCoordinator() -> Stay { Stay(host: URL(string: url)?.host) }
    func makeUIView(context: Context) -> WKWebView {
        web.navigationDelegate = context.coordinator
        // Only the song, on a white list (SiteFilter): without the filter the page is not loaded.
        if let u = URL(string: url), let host = u.host {
            SiteFilter.install(into: web, host: host) { ok in if ok { web.load(URLRequest(url: u)) } }
        }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// The page stays the song's page: no following its links (a site's own offers, its sign-in or its
    /// store) and no frames from other sites. An iOS app opens nothing that sells (CONVENCIONES §16.5).
    final class Stay: NSObject, WKNavigationDelegate {
        let host: String?
        init(host: String?) { self.host = host }
        /// Only the song's site (and its subdomains: ultimate-guitar.com → tabs.ultimate-guitar.com).
        static func allowed(_ u: URL?, host: String?) -> Bool {
            guard let u, let host else { return false }
            if u.scheme == "about" { return true }
            guard u.scheme == "https", let h = u.host else { return false }
            let site = SiteFilter.site(of: host)
            return h == site || h.hasSuffix("." + site)
        }
        private var loaded = false
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let main = a.targetFrame?.isMainFrame ?? true
            // After the first page, a tap on a link is not followed; redirects and frames of the same site are.
            if main && loaded && a.navigationType == .linkActivated { decisionHandler(.cancel); return }
            decisionHandler(Self.allowed(a.request.url, host: host) ? .allow : .cancel)
        }
        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
    }
}
