import BangCore
import SwiftUI

/// L'instrument d'une voix, d'après la note qu'elle envoie.
enum Instrument: Equatable {
    case kick, snare, rim, clap, closedHat, openHat, tom, cymbal, cowbell, keys, synth

    init(voice: Voice, note: Int) {
        if voice.isMelodic { self = .keys; return }
        if voice.type.hasPrefix("vd") {
            self = [.kick, .snare, .closedHat, .openHat, .tom, .cymbal][min(5, Int(voice.type.dropFirst(2)) ?? 0)]; return
        }
        if voice.type.hasPrefix("vfm") || voice.type.hasPrefix("mf") { self = .synth; return }
        if voice.type == "vk" { self = .kick; return }
        switch note {
        case 35, 36: self = .kick
        case 38, 40: self = .snare
        case 37: self = .rim
        case 39: self = .clap
        case 42, 44, 54: self = .closedHat
        case 46: self = .openHat
        case 41, 43, 45, 47, 48, 50, 60...68: self = .tom
        case 49, 51, 52, 53, 55, 57, 59: self = .cymbal
        case 56: self = .cowbell
        default: self = .keys
        }
    }

    var name: String {
        switch self {
        case .kick: return "grosse caisse"
        case .snare: return "caisse claire"
        case .rim: return "cercle de caisse"
        case .clap: return "claquement de mains"
        case .closedHat: return "charleston fermé"
        case .openHat: return "charleston ouvert"
        case .tom: return "tom"
        case .cymbal: return "cymbale"
        case .cowbell: return "cloche"
        case .keys: return "clavier"
        case .synth: return "synthé"
        }
    }
}

/// L'instrument dessiné : il bouge à chaque vraie frappe, puis se rendort.
struct DrumIcon: View {
    @Environment(\.uiScale) private var z
    let instrument: Instrument
    let hit: Double?
    static let ring = 0.4

    var body: some View {
        let live = hit.map { Player.now() - $0 < Self.ring } ?? false
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { clock in
            let t = hit.map { max(0, Player.now() + clock.date.timeIntervalSinceNow - $0) } ?? 9
            Canvas { ctx, size in
                draw(ctx, size, energy: t < Self.ring ? pow(1 - max(0, t) / Self.ring, 1.6) : 0, wave: sin(max(0, t) * 70))
            }
        }
    }

    /// Dessiné dans un carré de 40 × 36, puis mis à l'échelle.
    private func draw(_ base: GraphicsContext, _ size: CGSize, energy e: Double, wave: Double) {
        var ctx = base
        let k = min(size.width / 40, size.height / 36)
        ctx.translateBy(x: size.width / 2, y: size.height / 2); ctx.scaleBy(x: k, y: k)
        let hot = e > 0.05, skin = hot ? Theme.accent.opacity(0.35 + 0.65 * e) : Mat.paper
        func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path { Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double = 0) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r) }
        func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: Double) { var p = Path(); p.move(to: a); p.addLine(to: b); ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round)) }
        let steel = Color(white: 0.55), shell = Color(hex: 0x3A3531)

        /// Un fût vu de trois quarts : la peau ondule quand on la frappe.
        func drum(top: Double, w: Double, h: Double) {
            let r = 5.5
            var body = Path()
            body.move(to: CGPoint(x: -w / 2, y: top)); body.addLine(to: CGPoint(x: -w / 2, y: top + h))
            body.addQuadCurve(to: CGPoint(x: w / 2, y: top + h), control: CGPoint(x: 0, y: top + h + r * 2)); body.addLine(to: CGPoint(x: w / 2, y: top))
            body.closeSubpath()
            ctx.fill(body, with: .linearGradient(Gradient(colors: [shell, Color(hex: 0x5A524B), shell]), startPoint: CGPoint(x: -w / 2, y: 0), endPoint: CGPoint(x: w / 2, y: 0)))
            for x in [-0.36, -0.12, 0.12, 0.36] { line(CGPoint(x: x * w, y: top + 6), CGPoint(x: x * w, y: top + h + 2), steel, 1.2) }
            ctx.fill(oval(0, top, w + 2, r * 2 + 2), with: .color(steel))
            ctx.fill(oval(0, top, w - 1, r * 2 - 1), with: .color(skin))
            if hot { for q in [0.35, 0.7] { ctx.stroke(oval(0, top + wave * e, (w - 2) * (q + 0.3 * (1 - e)), (r * 2 - 2) * (q + 0.3 * (1 - e))), with: .color(Mat.print.opacity(e)), lineWidth: 1) } }
        }
        /// Une cymbale vue par la tranche, qui se balance.
        func plate(_ y: Double, _ w: Double, tilt: Double) {
            var c = ctx; c.translateBy(x: 0, y: y); c.rotate(by: .degrees(tilt))
            var p = Path()
            p.move(to: CGPoint(x: -w / 2, y: 1)); p.addQuadCurve(to: CGPoint(x: w / 2, y: 1), control: CGPoint(x: 0, y: -8)); p.addQuadCurve(to: CGPoint(x: -w / 2, y: 1), control: CGPoint(x: 0, y: 4))
            c.fill(p, with: .color(hot ? Theme.accent : Mat.brass))
            c.fill(Path(ellipseIn: CGRect(x: -4, y: -5.5, width: 8, height: 4)), with: .color(hot ? Mat.paper : Color(hex: 0xE4C583)))
        }

        switch instrument {
        case .kick:
            let d = 31 + 2.5 * e
            for s in [-1.0, 1] { line(CGPoint(x: s * 12, y: 11), CGPoint(x: s * 17, y: 17), steel, 2) }
            ctx.fill(oval(0, 0, d + 4, d + 4), with: .color(shell)); ctx.stroke(oval(0, 0, d + 3, d + 3), with: .color(steel), lineWidth: 1.5)
            ctx.fill(oval(0, 0, d, d), with: .color(skin))
            for i in 0..<8 { let a = Double(i) * .pi / 4 + 0.39; ctx.fill(oval(cos(a) * (d / 2 + 1), sin(a) * (d / 2 + 1), 3.4, 3.4), with: .color(steel)) }
            if hot { ctx.stroke(oval(0, 0, d * (1 - 0.7 * e), d * (1 - 0.7 * e)), with: .color(Mat.print.opacity(e)), lineWidth: 1.5) }
            ctx.draw(Text("!").font(Theme.mono(17, .bold)).foregroundColor(hot ? Mat.print : Theme.accent), at: CGPoint(x: 0, y: 0))
        case .snare: drum(top: -5, w: 33, h: 12)
        case .rim:
            drum(top: -3, w: 31, h: 11)
            line(CGPoint(x: -17, y: -14 + 6 * e), CGPoint(x: 14, y: -5), Color(hex: 0xD9B27A), 2.6)
        case .tom: drum(top: -9, w: 26, h: 21)
        case .clap:
            for s in [-1.0, 1] {       // deux mains qui se rejoignent
                var c = ctx; c.translateBy(x: s * (4 + 6 * (1 - e)), y: 1); c.rotate(by: .degrees(s * 14))
                c.fill(Path(roundedRect: CGRect(x: -5, y: -3, width: 10, height: 14), cornerRadius: 4), with: .color(skin))
                for f in 0..<4 { c.fill(Path(roundedRect: CGRect(x: -5 + Double(f) * 2.6, y: -13 + abs(Double(f) - 1.4), width: 2.1, height: 13), cornerRadius: 1), with: .color(skin)) }
            }
        case .closedHat, .openHat:
            let open = instrument == .openHat ? 5.0 : 1.2
            line(CGPoint(x: 0, y: -15), CGPoint(x: 0, y: 14), steel, 1.8)
            for s in [-1.0, 1] { line(CGPoint(x: 0, y: 9), CGPoint(x: s * 9, y: 17), steel, 1.8) }
            var c = ctx; c.scaleBy(x: 1, y: -1); c.translateBy(x: 0, y: -2)
            var p = Path(); p.move(to: CGPoint(x: -17, y: 1)); p.addQuadCurve(to: CGPoint(x: 17, y: 1), control: CGPoint(x: 0, y: -8)); p.addQuadCurve(to: CGPoint(x: -17, y: 1), control: CGPoint(x: 0, y: 4))
            c.fill(p, with: .color(Color(hex: 0x8F7038)))
            plate(-1 - open * (1 - 0.6 * e), 34, tilt: wave * e * (instrument == .openHat ? 11 : 5))
        case .cymbal:
            line(CGPoint(x: 0, y: -8), CGPoint(x: 0, y: 14), steel, 1.8)
            for s in [-1.0, 1] { line(CGPoint(x: 0, y: 9), CGPoint(x: s * 9, y: 17), steel, 1.8) }
            plate(-7, 38, tilt: -9 + wave * e * 14)
        case .cowbell:
            var c = ctx; c.rotate(by: .degrees(wave * e * 12))
            var p = Path(); p.move(to: CGPoint(x: -7, y: -12)); p.addLine(to: CGPoint(x: 7, y: -12)); p.addLine(to: CGPoint(x: 12, y: 12)); p.addLine(to: CGPoint(x: -12, y: 12)); p.closeSubpath()
            c.fill(p, with: .color(hot ? Theme.accent : Mat.brass)); c.fill(Path(ellipseIn: CGRect(x: -12, y: 9, width: 24, height: 6)), with: .color(Mat.print))
            c.stroke(Path(ellipseIn: CGRect(x: -4, y: -17, width: 8, height: 7)), with: .color(steel), lineWidth: 1.8)
        case .keys, .synth:
            let synth = instrument == .synth
            ctx.fill(rect(-19, -13, 38, 27, 2.5), with: .color(shell))
            if synth { for i in 0..<4 { ctx.fill(oval(-12 + Double(i) * 8, -7, 5, 5), with: .color(hot && i == 1 ? Theme.accent : Mat.paper)) } }
            else { ctx.fill(rect(-16, -10.5, 32, 4), with: .color(hot ? Theme.accent : Color(hex: 0x1C0F06))) }
            for i in 0..<7 { ctx.fill(rect(-17 + Double(i) * 4.9, -3 + (hot && i == 2 ? 1.5 : 0), 4.3, 15, 1), with: .color(hot && i == 2 ? Theme.accent : Mat.paper)) }
            for i in [0, 1, 3, 4, 5] { ctx.fill(rect(-13.9 + Double(i) * 4.9, -3, 3, 8.5, 0.6), with: .color(Mat.print)) }
        }
    }
}

/// Un pattern en tout petit : une ligne par voix, ses vraies frappes.
struct MiniPattern: View, Equatable {
    let voices: [Voice]
    let color: Color
    static func == (a: MiniPattern, b: MiniPattern) -> Bool { a.color == b.color && a.voices.map(\.dna) == b.voices.map(\.dna) }

    var body: some View {
        Canvas { ctx, size in
            let rows = voices.filter { !$0.isCC }.prefix(8)
            guard !rows.isEmpty else { return }
            let h = size.height / CGFloat(rows.count)
            for (r, v) in rows.enumerated() {
                let cells: [(on: Bool, w: Double)] = v.isBabka || !DNA.isPlain(v.dna)
                    ? Babka.parse(v.dna, cycle: 0).map { ($0.cell.trigger, $0.duration) }
                    : v.dna.prefix(32).map { (DNA.cell($0).trigger, 1) }
                let total = max(1, cells.reduce(0) { $0 + $1.w }), u = size.width / total
                var x = 0.0
                for c in cells {
                    if c.on { ctx.fill(Path(CGRect(x: x, y: CGFloat(r) * h, width: max(1, c.w * u - 0.8), height: max(1, h - 1))), with: .color(color)) }
                    x += c.w * u
                }
            }
        }
        .accessibilityHidden(true)
    }
}
