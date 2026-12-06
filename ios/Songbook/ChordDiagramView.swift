import SwiftUI

/// A chord's diagram for an instrument, in the variant `variant` — the PWA's ChordDiagram.vue.
/// A tap calls `onSelect`: whoever uses it decides what happens (open the variants, pick this
/// one). The user's own fingering (from smartChord) has an accent border.
struct ChordDiagramView: View {
    let name: String
    let instrument: String
    let grips: [Grip]
    /// Which of the variants (`Voicings.options`).
    var variant = 0
    var selected = false
    /// What a tap does, for VoiceOver.
    var hint = ""
    /// Bigger, for the popup of a chord of the lyrics.
    var zoom: CGFloat = 1
    var onSelect: () -> Void = {}

    static let frets = 5
    static let gapX: CGFloat = 14, gapY: CGFloat = 16, left: CGFloat = 14, top: CGFloat = 22

    var body: some View {
        let opts = Voicings.options(name, instrument, grips)
        let o = opts.isEmpty ? nil : opts[variant % opts.count]
        let isOwn = o?.own == true
        let strings = Voicings.instruments[instrument]?.tuning.count ?? 6
        let width = Self.left * 2 + CGFloat(strings - 1) * Self.gapX
        let height = Self.top + CGFloat(Self.frets) * Self.gapY + 8
        Button { onSelect() } label: {
            VStack(spacing: 2) {
                Text(name).font(.system(size: 15 * zoom, weight: .bold)).foregroundColor(Palette.accent)
                if let v = o?.voicing {
                    Canvas { ctx, _ in
                        var c = ctx
                        c.scaleBy(x: zoom, y: zoom)
                        draw(c, v, strings)
                    }.frame(width: width * zoom, height: height * zoom)
                } else {
                    Text(t("song.noShape")).font(.caption2).foregroundColor(Palette.muted).padding(.vertical, 16).padding(.horizontal, 4)
                }
            }
            .padding(.top, 6).padding(.horizontal, 4).padding(.bottom, 4)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(isOwn ? Palette.accent : Palette.line, lineWidth: isOwn ? 1.5 : 1))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? Palette.accent : Color.clear, lineWidth: 2).padding(-3))
            .padding(3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name).accessibilityHint(hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("chord-diagram")
    }

    private func sx(_ i: Int) -> CGFloat { Self.left + CGFloat(i) * Self.gapX }
    private func fy(_ f: Int, _ base: Int) -> CGFloat { Self.top + (CGFloat(f - base) + 0.5) * Self.gapY }

    private func draw(_ ctx: GraphicsContext, _ v: Voicing, _ strings: Int) {
        let ink = Palette.text, dim = Palette.muted
        let top = Self.top, bottom = Self.top + CGFloat(Self.frets) * Self.gapY
        func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ w: CGFloat) {
            var p = Path(); p.move(to: a); p.addLine(to: b)
            ctx.stroke(p, with: .color(color), lineWidth: w)
        }
        if v.base == 1 {
            line(CGPoint(x: sx(0), y: top), CGPoint(x: sx(strings - 1), y: top), ink, 4)
        } else {
            ctx.draw(Text("\(v.base)").font(.system(size: 10)).foregroundColor(dim), at: CGPoint(x: 2, y: top + Self.gapY * 0.5), anchor: .leading)
        }
        for f in 0...Self.frets {
            let y = top + CGFloat(f) * Self.gapY
            line(CGPoint(x: sx(0), y: y), CGPoint(x: sx(strings - 1), y: y), Palette.line2, 1)
        }
        for s in 0..<strings { line(CGPoint(x: sx(s), y: top), CGPoint(x: sx(s), y: bottom), dim, 1) }
        if let b = v.barre, let first = v.frets.firstIndex(where: { $0 == b }) {
            let r = CGRect(x: sx(first) - 5, y: fy(b, v.base) - 5, width: sx(v.frets.count - 1) - sx(first) + 10, height: 10)
            ctx.fill(Path(roundedRect: r, cornerRadius: 5), with: .color(ink))
        }
        for (i, f) in v.frets.enumerated() {
            if let f {
                if f == 0 {
                    ctx.stroke(Path(ellipseIn: CGRect(x: sx(i) - 3.5, y: top - 12.5, width: 7, height: 7)), with: .color(ink), lineWidth: 1.4)
                } else {
                    ctx.fill(Path(ellipseIn: CGRect(x: sx(i) - 5, y: fy(f, v.base) - 5, width: 10, height: 10)), with: .color(ink))
                }
            } else {
                ctx.draw(Text("×").font(.system(size: 11)).foregroundColor(dim), at: CGPoint(x: sx(i), y: top - 10))
            }
        }
    }
}
