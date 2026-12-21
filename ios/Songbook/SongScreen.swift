import SwiftUI
import UIKit

/// A chord whose variants are open. `at` = one occurrence in the lyrics (`line.segment`); without
/// it, the chord of the whole song (the strip).
struct VariantSlot: Equatable {
    var id: String
    var chord: String
    var at: String?
}

/// The chord of the lyrics whose diagrams are shown in the popup.
struct PopChord: Equatable {
    var chord: String
    var at: String
}

/// What the song page shows, from the saved song plus the changes not saved yet — the computed
/// values of the PWA's SongView.vue.
struct SongLogic {
    let song: Song
    let changes: SongChanges
    /// The instruments shown at once: the same for every song, this device's (`ViewPrefs`).
    let instruments: [String]

    var semis: Int { changes.transpose ?? song.transpose }
    var shapes: [String: String]? { changes.shapes ?? song.shapes }

    /// The own fingerings are only valid for the instrument they were saved with.
    func grips(_ id: String) -> [Grip] { song.instrument == id ? (song.grips ?? []) : [] }

    /// `instrument|chord` for the whole song, `instrument|chord@line.segment` for one occurrence.
    static func slotKey(_ id: String, _ chord: String, _ at: String? = nil) -> String {
        id + "|" + chord + (at.map { "@" + $0 } ?? "")
    }

    /// Does this occurrence have a variant of its own?
    func hasOwnShape(_ id: String, _ chord: String, _ at: String) -> Bool { shapes?[Self.slotKey(id, chord, at)] != nil }

    /// The index of the variant shown: the occurrence's own, else the song's, else the first.
    func variantOf(_ id: String, _ chord: String, _ at: String? = nil) -> Int {
        let own = at.flatMap { shapes?[Self.slotKey(id, chord, $0)] }
        guard let saved = own ?? shapes?[Self.slotKey(id, chord)] else { return 0 }
        return Voicings.options(chord, id, grips(id)).firstIndex { Voicings.shapeKey($0.voicing.frets) == saved } ?? 0
    }
}

/// The song page's state that is not saved: the changes (until «Save»), the open variants, the
/// popup and the instrument menu. A new one for each song (the screen has `.id(currentId)`).
@MainActor
final class SongSession: ObservableObject {
    @Published var changes = SongChanges()
    @Published var openVariants: VariantSlot?
    @Published var popChord: PopChord?
    @Published var instOpen = false

    // A value set back to the saved one is no longer a change.
    func setTranspose(_ n: Int, _ song: Song) { changes.transpose = n == song.transpose ? nil : n }
    func setShapes(_ v: [String: String], _ song: Song) { changes.shapes = v == song.shapes ? nil : v }

    func isOpen(_ id: String, _ chord: String, _ at: String? = nil) -> Bool {
        openVariants == VariantSlot(id: id, chord: chord, at: at)
    }

    func toggleVariants(_ id: String, _ chord: String, _ at: String? = nil) {
        openVariants = isOpen(id, chord, at) ? nil : VariantSlot(id: id, chord: chord, at: at)
    }

    /// Picks variant `i` of the open chord: for the whole song from the strip, for THAT occurrence
    /// from the popup.
    func pickVariant(_ i: Int, _ l: SongLogic) {
        guard let o = openVariants else { return }
        let opts = Voicings.options(o.chord, o.id, l.grips(o.id))
        guard opts.indices.contains(i) else { return }
        var next = l.shapes ?? [:]
        next[SongLogic.slotKey(o.id, o.chord, o.at)] = Voicings.shapeKey(opts[i].voicing.frets)
        setShapes(next, l.song)
        openVariants = nil
    }

    /// The instruments after adding or removing `id`; nil for the last one shown (its pill is
    /// disabled): with none there would be no diagrams to show.
    nonisolated static func toggled(_ id: String, _ current: [String]) -> [String]? {
        let on = current.contains(id)
        if on && current.count == 1 { return nil }
        return Voicings.ids.filter { $0 == id ? !on : current.contains($0) }
    }

    func showChord(_ chord: String, _ at: String) {
        popChord = popChord?.at == at ? nil : PopChord(chord: chord, at: at)
        if openVariants?.at != nil { openVariants = nil }
    }

    func closePop() {
        popChord = nil
        if openVariants?.at != nil { openVariants = nil }
    }
}

/// A song: chords over the lyrics, transpose, instruments, diagrams and their variants, and auto
/// scroll — the PWA's SongView.vue.
struct SongScreen: View {
    @ObservedObject var m: AppModel
    @StateObject private var session = SongSession()
    @State private var playing = false
    @State private var confirming = false
    /// Starting on its own: with Auto on it listens whenever the song is paused. At the end there is
    /// nothing left to scroll: it listens again when the reader scrolls up.
    @StateObject private var auto = AutoStartEngine()
    @State private var atEnd = false

    var body: some View {
        if let song = m.current {
            let l = SongLogic(song: song, changes: session.changes, instruments: m.view.instruments)
            let parsed = SongText.parse(song.body)
            let tr = SongText.transposer(parsed.chords, l.semis)
            ZStack(alignment: .bottom) {
                AutoScroll(playing: playing, pxPerSecond: scrollPxPerSecond(m.view.scrollSpeed), onEnd: { atEnd = true; stop() }, onLeaveEnd: { atEnd = false }) {
                    SongBody(m: m, session: session, l: l, parsed: parsed, tr: tr, onDelete: { confirming = true })
                }
                VStack(spacing: 8) {
                    autoNote
                    scroller(l)
                }
                if let pop = session.popChord {
                    Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { session.closePop() }
                    popup(pop, l)
                }
            }
            .onDisappear { stop(); auto.close() }
            .onAppear { syncAuto(parsed.chords.map(tr)) }
            .onChange(of: m.view.autoStart) { _ in syncAuto(parsed.chords.map(tr)) }
            .onChange(of: playing) { _ in syncAuto(parsed.chords.map(tr)) }
            .onChange(of: atEnd) { _ in syncAuto(parsed.chords.map(tr)) }
            .onChange(of: m.tuner) { _ in syncAuto(parsed.chords.map(tr)) }
            .onChange(of: l.semis) { _ in auto.setChords(parsed.chords.map(tr)) }
            .confirmationDialog(t("song.removeTitle", ["title": song.title]), isPresented: $confirming, titleVisibility: .visible) {
                Button(t("song.removeConfirm"), role: .destructive) { m.delete(song.id) }.accessibilityIdentifier("remove-confirm")
                Button(t("song.cancel"), role: .cancel) {}
            } message: { Text(t("song.removeBody")) }
        }
    }

    /// The chord tapped in the lyrics: its diagram for every instrument shown, side by side. A
    /// tap opens its variants here, and the one picked is only for THAT occurrence.
    private func popup(_ pop: PopChord, _ l: SongLogic) -> some View {
        let row = HStack(alignment: .top, spacing: 12) {
            ForEach(l.instruments, id: \.self) { id in
                VStack(spacing: 6) {
                    ChordDiagramView(name: pop.chord, instrument: id, grips: l.grips(id), variant: l.variantOf(id, pop.chord, pop.at),
                                     selected: session.isOpen(id, pop.chord, pop.at), hint: t("song.variants"), zoom: 1.6) {
                        session.toggleVariants(id, pop.chord, pop.at)
                    }
                    if l.instruments.count > 1 { Text(t("instruments.\(id)")).font(.footnote).foregroundColor(Palette.muted) }
                }
            }
        }
        return VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                row
                ScrollView(.horizontal, showsIndicators: false) { row }
            }
            if let o = session.openVariants, o.at == pop.at {
                VariantsRow(slot: o, l: l, session: session)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(Palette.card))
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .contain).accessibilityIdentifier("chord-pop")
    }

    private var autoActive: Bool { m.view.autoStart && !playing && !atEnd && !m.tuner }

    /// Opens or closes the microphone of the auto start as it becomes active or not.
    private func syncAuto(_ chords: [String]) {
        if autoActive {
            if auto.status == .off {
                auto.onStart = { if !playing { play() } }
                auto.open(chords)
            }
        } else {
            auto.close()
            auto.status = .off
        }
    }

    @ViewBuilder private var autoNote: some View {
        if autoActive && auto.status != .off {
            let text: String = {
                switch auto.status {
                case .listening: return auto.heard.map { t("song.autoHeard", ["chord": $0]) } ?? t("song.autoListening")
                case .denied: return t("tuner.denied")
                default: return t("tuner.noMic")
                }
            }()
            Text(text).font(.footnote).foregroundColor(Palette.muted).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Palette.card)).overlay(Capsule().stroke(Palette.line))
                .padding(.horizontal, 16)
                .accessibilityIdentifier("auto-status")
        }
    }

    private func scroller(_ l: SongLogic) -> some View {
        HStack(spacing: 8) {
            Button {
                // `.onChange(of: m.view.autoStart)` opens or closes the microphone.
                m.setView { $0.autoStart.toggle() }
            } label: {
                Text(t("song.auto")).font(.footnote.weight(.bold))
                    .foregroundColor(m.view.autoStart ? Palette.onAccent : Palette.muted)
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(Capsule().fill(m.view.autoStart ? Palette.accent : Palette.card))
                    .overlay(Capsule().stroke(m.view.autoStart ? Palette.accent : Palette.line))
            }
            .buttonStyle(.plain).accessibilityLabel(t("song.autoStart"))
            .accessibilityAddTraits(m.view.autoStart ? .isSelected : []).accessibilityIdentifier("auto-start")
            RoundButton(label: "−", help: t("song.slower"), id: "speed-down") { m.setView { $0.scrollSpeed = max(1, $0.scrollSpeed - 1) } }
                .disabled(m.view.scrollSpeed <= 1).opacity(m.view.scrollSpeed <= 1 ? 0.4 : 1)
            Button { playing ? stop() : play() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 20)).foregroundColor(Palette.onAccent)
                    .frame(width: 48, height: 48).background(Circle().fill(Palette.accent))
            }.buttonStyle(.plain).accessibilityLabel(playing ? t("song.pause") : t("song.play")).accessibilityIdentifier("autoscroll")
            Text(t("song.speed", ["n": m.view.scrollSpeed])).font(.footnote).foregroundColor(Palette.muted).frame(minWidth: 84).accessibilityIdentifier("speed")
            RoundButton(label: "+", help: t("song.faster"), id: "speed-up") { m.setView { $0.scrollSpeed = min(scrollMax, $0.scrollSpeed + 1) } }
                .disabled(m.view.scrollSpeed >= scrollMax).opacity(m.view.scrollSpeed >= scrollMax ? 0.4 : 1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Palette.card).shadow(color: .black.opacity(0.12), radius: 8, y: 2))
        .overlay(Capsule().stroke(Palette.line))
        .padding(.bottom, 14)
    }

    private func play() {
        playing = true
        m.scrolling = true
    }

    private func stop() {
        playing = false
        m.scrolling = false
    }
}

/// The variants of the open chord, in one row that scrolls sideways (no wrapping). Picking one
/// applies it (`SongSession.pickVariant`).
struct VariantsRow: View {
    let slot: VariantSlot
    let l: SongLogic
    @ObservedObject var session: SongSession

    var body: some View {
        let count = Voicings.options(slot.chord, slot.id, l.grips(slot.id)).count
        let current = l.variantOf(slot.id, slot.chord, slot.at)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<count, id: \.self) { i in
                    ChordDiagramView(name: slot.chord, instrument: slot.id, grips: l.grips(slot.id), variant: i,
                                     selected: i == current, hint: t("song.useVariant")) { session.pickVariant(i, l) }
                }
            }.padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.bg))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("song.variantsOf", ["chord": slot.chord]))
        .accessibilityIdentifier("chord-variants")
    }
}

/// What scrolls: title, controls, the strips of diagrams and the sheet.
struct SongBody: View {
    @ObservedObject var m: AppModel
    @ObservedObject var session: SongSession
    let l: SongLogic
    let parsed: ParsedSong
    let tr: (String) -> String
    let onDelete: () -> Void

    private var song: Song { l.song }
    private var scale: CGFloat { CGFloat(m.view.fontScale) }

    var body: some View {
        let chords = parsed.chords.map(tr)
        let tabs = SongText.tabLines(parsed.lines)
        let key = SongText.displayKey(song.key, parsed.chords, l.semis)
        let nb = m.neighbours(song.id)
        VStack(alignment: .leading, spacing: 10) {
            BackRow { m.back() }
            Text(m.browsing(song.id)).font(.footnote).foregroundColor(Palette.muted).lineLimit(1)
                .accessibilityIdentifier("song-browsing")
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.system(size: 22 * scale, weight: .bold)).foregroundColor(Palette.text)
                    if !song.artist.isEmpty { Text(song.artist).font(.system(size: 16 * scale)).foregroundColor(Palette.muted) }
                }
                Spacer()
                HStack(spacing: 4) {
                    navButton("‹", t("song.prev"), "song-prev-top", nb.prev)
                    navButton("›", t("song.next"), "song-next-top", nb.next)
                    ListPicker(m: m, songId: song.id, songLists: song.lists)
                    Button { m.toggleStar(song.id) } label: {
                        Text(song.star ? "★" : "☆").font(.system(size: 22)).foregroundColor(song.star ? LibraryView.gold : Palette.muted)
                            .frame(width: 40, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(t("library.star")).accessibilityAddTraits(song.star ? .isSelected : [])
                    .accessibilityIdentifier("song-view-star")
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button(t("song.edit")) { m.edit(song) }.buttonStyle(Pill(small: true)).accessibilityIdentifier("song-edit")
                // Only while there are changes: transpose and variants are
                // written to the song here, not when they are touched.
                if !session.changes.isEmpty {
                    Button(t("song.save")) { save() }.buttonStyle(Pill(filled: true, small: true)).accessibilityIdentifier("song-save")
                }
                Button(t("song.remove")) { onDelete() }.buttonStyle(Pill(small: true)).accessibilityIdentifier("song-remove")
            }
            controls(key, hasTabs: !tabs.isEmpty)
            if session.instOpen { instrumentMenu }
            if m.view.diagrams && !chords.isEmpty {
                ForEach(l.instruments, id: \.self) { id in strip(id, chords) }
            }
            Sheet(lines: parsed.lines, hidden: m.view.tabs ? [] : tabs, tr: tr, scale: scale,
                  isOwn: { c, at in l.instruments.contains { l.hasOwnShape($0, c, at) } },
                  onChord: { c, at in session.showChord(c, at) })
                .accessibilityElement(children: .contain).accessibilityIdentifier("song-sheet")   // contain: the chords keep their own id
            HStack {
                Button { if let p = nb.prev { m.open(p.id) } } label: {
                    Text("‹ " + (nb.prev?.title ?? t("song.prev"))).lineLimit(1)
                }.buttonStyle(Pill(small: true)).disabled(nb.prev == nil).opacity(nb.prev == nil ? 0.4 : 1).accessibilityIdentifier("song-prev")
                Spacer(minLength: 12)
                Button { if let n = nb.next { m.open(n.id) } } label: {
                    Text((nb.next?.title ?? t("song.next")) + " ›").lineLimit(1)
                }.buttonStyle(Pill(small: true)).disabled(nb.next == nil).opacity(nb.next == nil ? 0.4 : 1).accessibilityIdentifier("song-next")
            }
            .padding(.top, 24)
            .accessibilityElement(children: .contain).accessibilityLabel(t("song.navigation"))
            if let src = song.source, let url = URL(string: src) {
                Link(destination: url) { Text("\(t("song.source")): \(src)").font(.footnote).foregroundColor(Palette.muted).multilineTextAlignment(.leading) }
                    .padding(.top, 20)
            }
        }
        .padding(14).padding(.bottom, 96)
    }

    /// Previous / next in the library order (the list chosen, the search).
    private func navButton(_ label: String, _ help: String, _ id: String, _ target: Song?) -> some View {
        Button { if let s = target { m.open(s.id) } } label: {
            Text(label).font(.title2.weight(.bold)).foregroundColor(Palette.accent)
                .frame(width: 36, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(target == nil).opacity(target == nil ? 0.35 : 1)
        .accessibilityLabel(help).accessibilityIdentifier(id)
    }

    /// One instrument's diagrams. A tap opens that chord's variants below, for the whole song.
    private func strip(_ id: String, _ chords: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if l.instruments.count > 1 { Text(t("instruments.\(id)")).font(.footnote).foregroundColor(Palette.muted) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(chords.enumerated()), id: \.offset) { _, c in
                        ChordDiagramView(name: c, instrument: id, grips: l.grips(id), variant: l.variantOf(id, c),
                                         selected: session.isOpen(id, c), hint: t("song.variants")) { session.toggleVariants(id, c) }
                    }
                }.padding(.vertical, 2)
            }.accessibilityElement(children: .contain).accessibilityIdentifier("chord-strip")
            if let o = session.openVariants, o.id == id, o.at == nil {
                VariantsRow(slot: o, l: l, session: session)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("chord-strip-\(id)")
    }

    private func controls(_ key: String, hasTabs: Bool) -> some View {
        FlowLayout(spacing: 14, lineSpacing: 10) {
            HStack(spacing: 6) {
                RoundButton(label: "−", help: t("song.down"), id: "transpose-down") { transpose(-1) }
                Button { transpose(0) } label: {
                    VStack(spacing: 0) {
                        Text(t("song.key")).font(.caption2).foregroundColor(Palette.muted)
                        Text(key.isEmpty ? "—" : key).font(.headline).foregroundColor(Palette.text)
                        if l.semis != 0 { Text(l.semis > 0 ? "+\(l.semis)" : "\(l.semis)").font(.caption2).foregroundColor(Palette.text) }
                    }.frame(minWidth: 52)
                }.buttonStyle(.plain).accessibilityLabel(t("song.reset")).accessibilityValue(key).accessibilityIdentifier("transpose-reset")
                RoundButton(label: "+", help: t("song.up"), id: "transpose-up") { transpose(1) }
            }
            Button { session.instOpen.toggle() } label: {
                HStack(spacing: 4) {
                    ForEach(l.instruments, id: \.self) { id in
                        Text(t("instruments.\(id)")).font(.subheadline).foregroundColor(Palette.onAccent).lineLimit(1)
                            .padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(Palette.accent))
                    }
                    Text("▾").foregroundColor(Palette.muted)
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(Capsule().fill(Palette.card)).overlay(Capsule().stroke(Palette.line))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("song.instrument"))
            .accessibilityValue(l.instruments.map { t("instruments.\($0)") }.joined(separator: ", "))
            .accessibilityIdentifier("instrument")
            HStack(spacing: 6) {
                RoundButton(label: "A−", help: t("song.smaller"), id: "font-down") { font(-0.1) }
                RoundButton(label: "A+", help: t("song.bigger"), id: "font-up") { font(0.1) }
            }
            Button(t("tuner.open")) { m.tuner = true }.buttonStyle(Pill(small: true)).accessibilityIdentifier("open-tuner")
            Button(t("share.shareSong")) { m.share = .send(songId: song.id) }.buttonStyle(Pill(small: true)).accessibilityIdentifier("share-song")
            Toggle(isOn: Binding(get: { m.view.diagrams }, set: { v in m.setView { $0.diagrams = v } })) {
                Text(t("song.diagrams")).foregroundColor(Palette.text)
            }.toggleStyle(.switch).tint(Palette.accent).fixedSize().accessibilityIdentifier("toggle-diagrams")
            Toggle(isOn: Binding(get: { m.view.tabs }, set: { v in m.setView { $0.tabs = v } })) {
                Text(t("song.tabs")).foregroundColor(hasTabs ? Palette.text : Palette.muted)
            }.toggleStyle(.switch).tint(Palette.accent).fixedSize().disabled(!hasTabs)
                .accessibilityHint(hasTabs ? "" : t("song.tabsNo")).accessibilityIdentifier("toggle-tabs")
            Toggle(isOn: Binding(get: { m.view.keepAwake }, set: { v in m.setView { $0.keepAwake = v } })) {
                Text(t("song.keepAwake")).foregroundColor(Palette.text)
            }.toggleStyle(.switch).tint(Palette.accent).fixedSize()
                .accessibilityHint(t("song.keepAwakeHint")).accessibilityIdentifier("toggle-awake")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line))
    }

    /// Every instrument as a pill: ✓ shown, + not shown. The last one shown cannot be removed.
    private var instrumentMenu: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Voicings.ids, id: \.self) { id in
                let on = l.instruments.contains(id)
                let locked = on && l.instruments.count == 1
                Button {
                    // For every song and at once: it does not wait for «Save».
                    if let next = SongSession.toggled(id, l.instruments) { m.setView { $0.instruments = next } }
                } label: {
                    Text((on ? "✓ " : "+ ") + t("instruments.\(id)")).font(.subheadline)
                        .foregroundColor(on ? Palette.onAccent : Palette.text)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(on ? Palette.accent : Color.clear))
                        .overlay(Capsule().stroke(on ? Palette.accent : Palette.line))
                }
                .buttonStyle(.plain).disabled(locked).opacity(locked ? 0.7 : 1)
                .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("instrument-\(id)")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.card).shadow(color: .black.opacity(0.15), radius: 10, y: 3))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
        .accessibilityElement(children: .contain).accessibilityLabel(t("song.instrument"))
    }

    private func transpose(_ d: Int) {
        var n = l.semis + d
        if n > 6 { n -= 12 }
        if n < -5 { n += 12 }
        if d == 0 { n = 0 }
        session.setTranspose(n, song)
    }

    private func save() {
        m.saveChanges(song.id, session.changes)
        session.changes = SongChanges()
    }

    /// Font size: this device only, written at once (no «Save»).
    private func font(_ d: Double) {
        let v = (min(2, max(0.7, m.view.fontScale + d)) * 10).rounded() / 10
        m.setView { $0.fontScale = v }
    }
}

/// The lines of the song. Each chord stays over its syllable, and a line wraps by segments. A
/// chord's occurrence is `line.segment` (indexes in the parsed lines); one with a variant of its
/// own is underlined with dots.
struct Sheet: View {
    let lines: [Line]
    /// Not drawn (the tablature, when hidden); the others keep their index.
    let hidden: Set<Int>
    let tr: (String) -> String
    let scale: CGFloat
    let isOwn: (String, String) -> Bool
    let onChord: (String, String) -> Void

    var body: some View {
        // The lyrics and chords go in a fixed-width (monospaced) type, like on paper: every letter takes
        // the same width, so a chord falls on its syllable. Section titles keep the normal type.
        let size = 17 * scale
        VStack(alignment: .leading, spacing: 3 * scale) {
            ForEach(Array(lines.enumerated()).filter { !hidden.contains($0.offset) }, id: \.offset) { i, line in
                switch line {
                case .section(let label):
                    Text(label).font(.system(size: size * 0.95, weight: .bold)).foregroundColor(Palette.accent).padding(.top, size * 0.6)
                case .blank:
                    Color.clear.frame(height: size * 0.6)
                case .tab(let text):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(text).font(.system(size: size * 0.8, design: .monospaced)).foregroundColor(Palette.text).fixedSize()
                    }.padding(8).background(RoundedRectangle(cornerRadius: 10).fill(Palette.card2))
                case .lyric(let text):
                    Text(text).font(.system(size: size, design: .monospaced)).foregroundColor(Palette.text).fixedSize(horizontal: false, vertical: true)
                case .pair(let segs):
                    segments(segs, line: i, size: size, only: false)
                case .chords(let segs):
                    segments(segs, line: i, size: size, only: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func segments(_ segs: [Segment], line: Int, size: CGFloat, only: Bool) -> some View {
        FlowLayout(spacing: only ? size * 0.4 : 0, lineSpacing: 2) {
            ForEach(Array(segs.enumerated()), id: \.offset) { j, s in
                VStack(alignment: .leading, spacing: 0) {
                    chordCell(s, at: "\(line).\(j)", size: size)
                    if !only {
                        // Spaces as no-break spaces: a trailing space keeps its width.
                        Text((s.text.isEmpty ? " " : s.text).replacingOccurrences(of: " ", with: "\u{00A0}"))
                            .font(.system(size: size, design: .monospaced)).foregroundColor(Palette.text).fixedSize()
                    }
                }
            }
        }
    }

    @ViewBuilder private func chordCell(_ s: Segment, at: String, size: CGFloat) -> some View {
        if let c = s.chord {
            if s.ann {
                Text(c).font(.system(size: size, design: .monospaced)).foregroundColor(Palette.muted).padding(.trailing, size * 0.35).fixedSize()
            } else {
                let name = tr(c)
                Button { onChord(name, at) } label: {
                    Text(name).font(.system(size: size, weight: .bold, design: .monospaced)).foregroundColor(Palette.accent)
                        .underline(isOwn(name, at), pattern: .dot, color: Palette.accent)
                        .padding(.trailing, size * 0.35).fixedSize()
                }.buttonStyle(.plain).accessibilityIdentifier("chord")
            }
        } else {
            Text("\u{200B}").font(.system(size: size, weight: .bold, design: .monospaced))
        }
    }
}

/// Lays its children left to right and starts a new row when the next does not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 0
    var lineSpacing: CGFloat = 0

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], sizes: [CGSize], size: CGSize) {
        var points: [CGPoint] = [], sizes: [CGSize] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0 && x + s.width > width { x = 0; y += rowH + lineSpacing; rowH = 0 }
            points.append(CGPoint(x: x, y: y)); sizes.append(s)
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            rowH = max(rowH, s.height)
        }
        return (points, sizes, CGSize(width: maxX, height: y + rowH))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        let r = arrange(w, subviews)
        return CGSize(width: proposal.width ?? r.size.width, height: r.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(bounds.width, subviews)
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + r.points[i].x, y: bounds.minY + r.points[i].y), anchor: .topLeading, proposal: ProposedViewSize(r.sizes[i]))
        }
    }
}

/// A scroll view the app can move by itself: the auto scroll (iOS 16 has no offset API in
/// SwiftUI's ScrollView). The content is SwiftUI, hosted inside a UIScrollView.
struct AutoScroll<Content: View>: UIViewRepresentable {
    let playing: Bool
    let pxPerSecond: Double
    let onEnd: () -> Void
    /// After reaching the end, the reader scrolled back up.
    let onLeaveEnd: () -> Void
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let sv = UIScrollView()
        sv.alwaysBounceVertical = true
        sv.backgroundColor = .clear
        let host = UIHostingController(rootView: content())
        host.sizingOptions = .intrinsicContentSize
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        sv.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: sv.contentLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: sv.contentLayoutGuide.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: sv.contentLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: sv.contentLayoutGuide.bottomAnchor),
            host.view.widthAnchor.constraint(equalTo: sv.frameLayoutGuide.widthAnchor),
        ])
        context.coordinator.host = host
        context.coordinator.scroll = sv
        sv.delegate = context.coordinator
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        let c = context.coordinator
        c.host?.rootView = content()
        c.speed = pxPerSecond
        c.onEnd = onEnd
        c.onLeaveEnd = onLeaveEnd
        c.set(playing)
    }

    static func dismantleUIView(_ sv: UIScrollView, coordinator: Coordinator) { coordinator.set(false) }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var host: UIHostingController<Content>?
        weak var scroll: UIScrollView?
        var speed = 0.0
        var onEnd: () -> Void = {}
        var onLeaveEnd: () -> Void = {}
        private var ended = false
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        private var carry = 0.0

        func set(_ on: Bool) {
            if on && link == nil {
                last = 0; carry = 0
                let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
                l.add(to: .main, forMode: .common)
                link = l
            } else if !on, let l = link {
                l.invalidate(); link = nil
            }
        }

        private func maxY(_ sv: UIScrollView) -> Double {
            max(0, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
        }

        func scrollViewDidScroll(_ sv: UIScrollView) {
            guard ended, sv.contentOffset.y < maxY(sv) - 2 else { return }
            ended = false
            let leave = onLeaveEnd
            DispatchQueue.main.async { leave() }
        }

        @objc private func tick(_ l: CADisplayLink) {
            guard let sv = scroll else { return }
            let dt = last == 0 ? 0 : l.timestamp - last
            last = l.timestamp
            carry += speed * dt
            let whole = carry.rounded(.down)
            guard whole >= 1 else { return }
            carry -= whole
            let maxY = self.maxY(sv)
            let y = min(sv.contentOffset.y + whole, maxY)
            sv.contentOffset = CGPoint(x: 0, y: y)
            if y >= maxY - 0.5 {
                set(false)
                ended = true
                let end = onEnd
                DispatchQueue.main.async { end() }
            }
        }
    }
}
