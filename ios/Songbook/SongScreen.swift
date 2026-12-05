import SwiftUI
import UIKit

/// A song: chords over the lyrics, transpose, instrument, diagrams and auto scroll — the PWA's
/// SongView.vue.
struct SongScreen: View {
    @ObservedObject var m: AppModel
    @State private var playing = false
    @State private var popChord: String?
    @State private var confirming = false

    var body: some View {
        if let song = m.current {
            let parsed = SongText.parse(song.body)
            let semis = song.transpose
            let tr = SongText.transposer(parsed.chords, semis)
            let instrument = song.instrument ?? m.prefs.instrument
            let grips = song.instrument == instrument ? (song.grips ?? []) : []
            let speed = song.speed
            ZStack(alignment: .bottom) {
                AutoScroll(playing: playing, pxPerSecond: 6 + Double(speed) * 7, onEnd: { stop() }) {
                    SongBody(m: m, song: song, parsed: parsed, tr: tr, instrument: instrument, grips: grips,
                             onChord: { c in popChord = popChord == c ? nil : c }, onDelete: { confirming = true })
                }
                scroller(song, speed)
                if let c = popChord {
                    Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { popChord = nil }
                    ChordDiagramView(name: c, instrument: instrument, grips: grips).scaleEffect(1.6)
                        .frame(maxHeight: .infinity, alignment: .center).accessibilityIdentifier("chord-pop")
                }
            }
            .onDisappear { stop() }
            .confirmationDialog(t("song.removeTitle", ["title": song.title]), isPresented: $confirming, titleVisibility: .visible) {
                Button(t("song.removeConfirm"), role: .destructive) { m.delete(song.id) }.accessibilityIdentifier("remove-confirm")
                Button(t("song.cancel"), role: .cancel) {}
            } message: { Text(t("song.removeBody")) }
        }
    }

    private func scroller(_ song: Song, _ speed: Int) -> some View {
        HStack(spacing: 8) {
            RoundButton(label: "−", help: t("song.slower"), id: "speed-down") { m.patch(song.id) { $0.speed = max(1, speed - 1) } }
            Button { playing ? stop() : play() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 20)).foregroundColor(Palette.onAccent)
                    .frame(width: 48, height: 48).background(Circle().fill(Palette.accent))
            }.buttonStyle(.plain).accessibilityLabel(playing ? t("song.pause") : t("song.play")).accessibilityIdentifier("autoscroll")
            Text(t("song.speed", ["n": speed])).font(.footnote).foregroundColor(Palette.muted).frame(minWidth: 84).accessibilityIdentifier("speed")
            RoundButton(label: "+", help: t("song.faster"), id: "speed-up") { m.patch(song.id) { $0.speed = min(10, speed + 1) } }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Palette.card).shadow(color: .black.opacity(0.12), radius: 8, y: 2))
        .overlay(Capsule().stroke(Palette.line))
        .padding(.bottom, 14)
    }

    private func play() {
        playing = true
        // The screen does not turn off while you play.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func stop() {
        playing = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

/// What scrolls: title, controls, the strip of diagrams and the sheet.
struct SongBody: View {
    @ObservedObject var m: AppModel
    let song: Song
    let parsed: ParsedSong
    let tr: (String) -> String
    let instrument: String
    let grips: [Grip]
    let onChord: (String) -> Void
    let onDelete: () -> Void

    private var scale: CGFloat { CGFloat(m.prefs.fontScale) }

    var body: some View {
        let chords = parsed.chords.map(tr)
        let key = SongText.displayKey(song.key, parsed.chords, song.transpose)
        VStack(alignment: .leading, spacing: 10) {
            BackRow { m.back() }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.system(size: 22 * scale, weight: .bold)).foregroundColor(Palette.text)
                    if !song.artist.isEmpty { Text(song.artist).font(.system(size: 16 * scale)).foregroundColor(Palette.muted) }
                }
                Spacer()
                Button(t("song.edit")) { m.edit(song) }.buttonStyle(Pill(small: true)).accessibilityIdentifier("song-edit")
                Button(t("song.remove")) { onDelete() }.buttonStyle(Pill(small: true)).accessibilityIdentifier("song-remove")
            }
            controls(key)
            if m.prefs.diagrams && !chords.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chords, id: \.self) { c in ChordDiagramView(name: c, instrument: instrument, grips: grips).id(c + instrument) }
                    }.padding(.vertical, 2)
                }.accessibilityIdentifier("chord-strip")
            }
            Sheet(lines: parsed.lines, tr: tr, scale: scale, onChord: onChord)
                .accessibilityElement(children: .contain).accessibilityIdentifier("song-sheet")   // contain: the chords keep their own id
            if let src = song.source, let url = URL(string: src) {
                Link(destination: url) { Text("\(t("song.source")): \(src)").font(.footnote).foregroundColor(Palette.muted).multilineTextAlignment(.leading) }
                    .padding(.top, 20)
            }
        }
        .padding(14).padding(.bottom, 96)
    }

    private func controls(_ key: String) -> some View {
        FlowLayout(spacing: 14, lineSpacing: 10) {
            HStack(spacing: 6) {
                RoundButton(label: "−", help: t("song.down"), id: "transpose-down") { transpose(-1) }
                Button { transpose(0) } label: {
                    VStack(spacing: 0) {
                        Text(t("song.key")).font(.caption2).foregroundColor(Palette.muted)
                        Text(key.isEmpty ? "—" : key).font(.headline).foregroundColor(Palette.text)
                        if song.transpose != 0 { Text(song.transpose > 0 ? "+\(song.transpose)" : "\(song.transpose)").font(.caption2).foregroundColor(Palette.text) }
                    }.frame(minWidth: 52)
                }.buttonStyle(.plain).accessibilityLabel(t("song.reset")).accessibilityValue(key).accessibilityIdentifier("transpose-reset")
                RoundButton(label: "+", help: t("song.up"), id: "transpose-up") { transpose(1) }
            }
            Menu {
                Picker(t("song.instrument"), selection: Binding(get: { instrument }, set: { pick($0) })) {
                    ForEach(Voicings.ids, id: \.self) { Text(t("instruments.\($0)")).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(t("instruments.\(instrument)")).foregroundColor(Palette.text)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundColor(Palette.muted)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.card2)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
            }.accessibilityLabel(t("song.instrument")).accessibilityIdentifier("instrument")
            HStack(spacing: 6) {
                RoundButton(label: "A−", help: t("song.smaller"), id: "font-down") { font(-0.1) }
                RoundButton(label: "A+", help: t("song.bigger"), id: "font-up") { font(0.1) }
            }
            Toggle(isOn: Binding(get: { m.prefs.diagrams }, set: { v in m.setPrefs { $0.diagrams = v } })) {
                Text(t("song.diagrams")).foregroundColor(Palette.text)
            }.toggleStyle(.switch).tint(Palette.accent).fixedSize().accessibilityIdentifier("toggle-diagrams")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line))
    }

    private func transpose(_ d: Int) {
        var n = song.transpose + d
        if n > 6 { n -= 12 }
        if n < -5 { n += 12 }
        if d == 0 { n = 0 }
        m.patch(song.id) { $0.transpose = n }
    }

    private func pick(_ v: String) {
        m.patch(song.id) { $0.instrument = v }
        m.setPrefs { $0.instrument = v }
    }

    private func font(_ d: Double) {
        let v = (min(2, max(0.7, m.prefs.fontScale + d)) * 10).rounded() / 10
        m.setPrefs { $0.fontScale = v }
    }
}

/// The lines of the song. Each chord stays over its syllable, and a line wraps by segments.
struct Sheet: View {
    let lines: [Line]
    let tr: (String) -> String
    let scale: CGFloat
    let onChord: (String) -> Void

    var body: some View {
        let size = 17 * scale
        VStack(alignment: .leading, spacing: 3 * scale) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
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
                    Text(text).font(.system(size: size)).foregroundColor(Palette.text).fixedSize(horizontal: false, vertical: true)
                case .pair(let segs):
                    segments(segs, size: size, only: false)
                case .chords(let segs):
                    segments(segs, size: size, only: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func segments(_ segs: [Segment], size: CGFloat, only: Bool) -> some View {
        FlowLayout(spacing: only ? size * 0.4 : 0, lineSpacing: 2) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading, spacing: 0) {
                    chordCell(s, size: size)
                    if !only {
                        // Spaces as no-break spaces: a trailing space keeps its width.
                        Text((s.text.isEmpty ? " " : s.text).replacingOccurrences(of: " ", with: "\u{00A0}"))
                            .font(.system(size: size)).foregroundColor(Palette.text).fixedSize()
                    }
                }
            }
        }
    }

    @ViewBuilder private func chordCell(_ s: Segment, size: CGFloat) -> some View {
        if let c = s.chord {
            if s.ann {
                Text(c).font(.system(size: size)).foregroundColor(Palette.muted).padding(.trailing, size * 0.35).fixedSize()
            } else {
                let name = tr(c)
                Button { onChord(name) } label: {
                    Text(name).font(.system(size: size, weight: .bold)).foregroundColor(Palette.accent).padding(.trailing, size * 0.35).fixedSize()
                }.buttonStyle(.plain).accessibilityIdentifier("chord")
            }
        } else {
            Text("\u{200B}").font(.system(size: size, weight: .bold))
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
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        let c = context.coordinator
        c.host?.rootView = content()
        c.speed = pxPerSecond
        c.onEnd = onEnd
        c.set(playing)
    }

    static func dismantleUIView(_ sv: UIScrollView, coordinator: Coordinator) { coordinator.set(false) }

    final class Coordinator: NSObject {
        var host: UIHostingController<Content>?
        weak var scroll: UIScrollView?
        var speed = 0.0
        var onEnd: () -> Void = {}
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

        @objc private func tick(_ l: CADisplayLink) {
            guard let sv = scroll else { return }
            let dt = last == 0 ? 0 : l.timestamp - last
            last = l.timestamp
            carry += speed * dt
            let whole = carry.rounded(.down)
            guard whole >= 1 else { return }
            carry -= whole
            let maxY = max(0, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            let y = min(sv.contentOffset.y + whole, maxY)
            sv.contentOffset = CGPoint(x: 0, y: y)
            if y >= maxY - 0.5 {
                set(false)
                let end = onEnd
                DispatchQueue.main.async { end() }
            }
        }
    }
}
