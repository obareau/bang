import AppKit
import SwiftUI

/// Les pièces de la machine : matières, vumètres, potards, détonateur.
enum Mat {
    static let paper = Color(hex: 0xEDE8DE), shade = Color(hex: 0xD3CCBF), print = Color(hex: 0x1A1816)
    static let plate = Color(hex: 0x161412), cap = Color(hex: 0x2A2725), rubber = Color(hex: 0x24211F), rubber2 = Color(hex: 0x1A1817)
    static let brass = Color(hex: 0xC9A15A), rust = Color(hex: 0x7A380B)
    /// Trame ordonnée 4×4, la même partout.
    static let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }
}

// MARK: - Vumètres

/// Ce que montre une aiguille : elle monte d'un coup et retombe à vitesse
/// constante. Écrit depuis le fil audio ou MIDI, lu par l'interface.
final class Meter: ObservableObject, @unchecked Sendable {
    /// Vrai tant que l'aiguille a quelque chose à montrer : au repos, rien ne se redessine.
    @Published private(set) var awake = false
    let floor: Double
    private let fall: Double                   // par seconde
    private var marks: [(t: Double, v: Double)] = []
    private var stirring = false
    private let lock = NSLock()

    init(floor: Double, fall: Double) { self.floor = floor; self.fall = fall }
    static var now: Double { ProcessInfo.processInfo.systemUptime }

    func hit(_ v: Double, at t: Double = Meter.now) {
        guard v > floor else { return }
        lock.lock()
        marks.removeAll { t - $0.t > 4 }
        marks.append((t, v))
        let wake = !stirring
        stirring = true
        lock.unlock()
        if wake { DispatchQueue.main.async { [weak self] in self?.awake = true; self?.settle() } }
    }

    func level(at t: Double = Meter.now) -> Double {
        lock.lock(); defer { lock.unlock() }
        return marks.reduce(floor) { $1.t <= t ? max($0, $1.v - (t - $1.t) * fall) : $0 }
    }

    private func settle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            let t = Meter.now
            self.lock.lock()
            let quiet = self.marks.allSatisfy { $0.t <= t && $0.v - (t - $0.t) * self.fall <= self.floor }
            if quiet { self.marks = []; self.stirring = false }
            self.lock.unlock()
            if quiet { self.awake = false } else { self.settle() }
        }
    }

    /// Place de l'aiguille (0…1) : −60 dB à gauche, 0 à droite, le haut de l'échelle étalé.
    static func dbPlace(_ db: Double) -> Double { pow(max(0, min(1, (db + 60) / 60)), 1.8) }
    static func velPlace(_ v: Double) -> Double { max(0, min(1, v / 127)) }
}

/// Un cadran clair à aiguille.
struct Dial: View {
    @Environment(\.uiScale) private var z
    @ObservedObject var meter: Meter
    let name: String
    let marks: [(Double, String)]
    let hot: Double
    let place: (Double) -> Double
    let text: (Double) -> String
    fileprivate static let half = 0.66

    var body: some View {
        ZStack {
            Face(marks: marks.map(\.0), names: marks.map(\.1), hot: hot, z: z).equatable()
            Needle(meter: meter, awake: meter.awake, name: name.uppercased(), hot: hot, z: z, place: place, text: text)
        }
        .background(Mat.paper)
        .clipShape(RoundedRectangle(cornerRadius: 4 * z))
        .overlay(RoundedRectangle(cornerRadius: 4 * z).strokeBorder(Color(white: 0.30), lineWidth: 1.5))
        .accessibilityElement().accessibilityLabel("Niveau \(name)")
    }

    /// L'aiguille et sa valeur, en AppKit : trente images par seconde sans réveiller toute l'interface.
    private struct Needle: NSViewRepresentable {
        let meter: Meter
        let awake: Bool
        let name: String
        let hot: Double
        let z: CGFloat
        let place: (Double) -> Double
        let text: (Double) -> String

        func makeNSView(context: Context) -> Drawing { Drawing() }
        func updateNSView(_ v: Drawing, context: Context) { v.dial = self; v.run(awake) }
        static func dismantleNSView(_ v: Drawing, coordinator: ()) { v.run(false) }

        final class Drawing: NSView {
            var dial: Needle? { didSet { needsDisplay = true } }
            private var timer: Timer?
            override var isFlipped: Bool { true }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            func run(_ on: Bool) {
                if on, timer == nil {
                    let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated { self?.needsDisplay = true }
                    }
                    RunLoop.main.add(t, forMode: .common)      // aussi pendant qu'on glisse un bouton
                    timer = t
                } else if !on { timer?.invalidate(); timer = nil }
            }

            override func draw(_ dirtyRect: NSRect) {
                guard let d = dial else { return }
                let z = d.z, v = d.awake ? d.meter.level() : d.meter.floor, w = bounds.width, h = bounds.height
                let a = (d.place(v) * 2 - 1) * Dial.half, c = NSPoint(x: w / 2, y: h * 1.14), r = h * 0.96
                let black = NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1)
                let orange = NSColor(srgbRed: 0.976, green: 0.451, blue: 0.086, alpha: 1)
                let p = NSBezierPath()
                p.move(to: c); p.line(to: NSPoint(x: c.x + r * sin(a), y: c.y - r * cos(a)))
                p.lineWidth = 1.5 * z; black.setStroke(); p.stroke()
                black.setFill(); NSRect(x: 0, y: h - 15 * z, width: w, height: 15 * z).fill()
                let font = NSFont(name: "Menlo-Bold", size: 8 * z) ?? .boldSystemFont(ofSize: 8 * z)
                func label(_ s: String, _ color: NSColor) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]) }
                label(d.name, .white).draw(at: NSPoint(x: 6 * z, y: h - 12.5 * z))
                let t = label(d.text(v), d.place(v) > d.hot ? orange : NSColor(white: 0.6, alpha: 1))
                t.draw(at: NSPoint(x: w - 6 * z - t.size().width, y: h - 12.5 * z))
            }
        }
    }

    /// Le cadran, dessiné une fois : seule l'aiguille bouge.
    private struct Face: View, Equatable {
        let marks: [Double]
        let names: [String]
        let hot: Double
        let z: CGFloat
        var body: some View {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height * 1.14), R = size.height * 0.88
                func angle(_ x: Double) -> Double { -Double.pi / 2 + (x * 2 - 1) * Dial.half }
                func at(_ x: Double, _ r: Double) -> CGPoint { CGPoint(x: c.x + r * cos(angle(x)), y: c.y + r * sin(angle(x))) }
                func arc(_ a: Double, _ b: Double, _ color: Color, _ w: Double) {
                    var p = Path()
                    p.addArc(center: c, radius: R, startAngle: .radians(angle(a)), endAngle: .radians(angle(b)), clockwise: false)
                    ctx.stroke(p, with: .color(color), lineWidth: w)
                }
                arc(0, hot, Theme.bg, 1.2 * z); arc(hot, 1, Theme.accent, 3 * z)
                for (x, s) in zip(marks, names) {
                    let color = x >= hot ? Color(hex: 0xC2500A) : Theme.bg
                    var p = Path(); p.move(to: at(x, R)); p.addLine(to: at(x, R + 4 * z))
                    ctx.stroke(p, with: .color(color), lineWidth: 1.2 * z)
                    ctx.draw(Text(s).font(Theme.mono(7 * z, .bold)).foregroundColor(color), at: at(x, R + 9 * z))
                }
            }
        }
    }
}

// MARK: - Potard

/// On tourne en glissant vers le haut ou le bas ; double-clic : valeur d'origine.
struct Knob: View {
    @Environment(\.uiScale) private var z
    let label: String
    @Binding var value: Double
    let normal: Double
    @StateObject private var start = Box<Double?>(nil)

    var body: some View {
        VStack(spacing: 2 * z) {
            ZStack {
                Ticks(value: value, z: z).equatable()
                Circle().fill(Color.black).frame(width: 34 * z, height: 34 * z).offset(y: 2 * z)
                Circle().fill(LinearGradient(colors: [Color(hex: 0x4A4643), Color(hex: 0x1D1B1A)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)).frame(width: 32 * z, height: 32 * z)
                Capsule().fill(Mat.paper).frame(width: 3 * z, height: 11 * z).offset(y: -9 * z)
                    .rotationEffect(.degrees(-135 + 270 * value))
            }
            .frame(width: 50 * z, height: 47 * z)
            Text(label).font(Theme.mono(8.5 * z, .bold)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
            Text("\(Int((value * 100).rounded()))").font(Theme.mono(10 * z, .bold)).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { v in
                if start.value == nil { start.value = value }
                value = min(1, max(0, (start.value ?? value) + (v.translation.width - v.translation.height) / (140 * z)))
            }
            .onEnded { _ in start.value = nil })
        .simultaneousGesture(TapGesture(count: 2).onEnded { value = normal })
        .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int(value * 100)) %")
        .accessibilityAdjustableAction { value = min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05))) }
    }

    private struct Ticks: View, Equatable {
        let value: Double
        let z: CGFloat
        var body: some View {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                for k in 0...20 {
                    let f = Double(k) / 20, a = (-225 + 270 * f) * Double.pi / 180, big = k % 5 == 0, r = (big ? 24 : 22.5) * z
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + 19.5 * z * cos(a), y: c.y + 19.5 * z * sin(a)))
                    p.addLine(to: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
                    ctx.stroke(p, with: .color(f <= value + 0.001 && value > 0 ? Theme.accent : Theme.dim), lineWidth: (big ? 2 : 1.2) * z)
                }
            }
        }
    }
}

// MARK: - Détonateur

/// GÉNÉRER : on enfonce la poignée, et le pattern explose. Elle descend aussi avec ⌘G.
struct Detonator: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button { model.generate() } label: { Color.clear.frame(height: 92 * z).contentShape(Rectangle()) }
            .buttonStyle(Plunger(fired: model.blast != nil, z: z))
            .help("Générer un nouveau pattern (⌘G). Plus il y a de CHAOS, plus ça éclate.")
            .accessibilityLabel("Générer")
    }

    private struct Plunger: ButtonStyle {
        let fired: Bool
        let z: CGFloat
        func makeBody(configuration: Configuration) -> some View {
            let down = configuration.isPressed || fired
            configuration.label
                .background { Rod(z: z).offset(y: down ? 21 * z : 0).animation(.easeOut(duration: down ? 0.05 : 0.35), value: down) }
                .overlay { Crate(lit: fired, z: z).allowsHitTesting(false) }
                .clipped()
        }
    }

    /// La poignée en T et sa tige.
    private struct Rod: View {
        let z: CGFloat
        var body: some View {
            Canvas { ctx, size in
                let m = size.width / 2
                ctx.fill(Path(CGRect(x: m - 4 * z, y: 8 * z, width: 8 * z, height: 60 * z)),
                         with: .linearGradient(Gradient(colors: [Color(white: 0.75), Color(white: 0.35)]), startPoint: CGPoint(x: m - 4 * z, y: 0), endPoint: CGPoint(x: m + 4 * z, y: 0)))
                let bar = CGRect(x: m - 62 * z, y: 3 * z, width: 124 * z, height: 13 * z)
                ctx.fill(Path(roundedRect: bar.offsetBy(dx: 0, dy: 2 * z), cornerRadius: 6 * z), with: .color(.black))
                ctx.fill(Path(roundedRect: bar, cornerRadius: 6 * z), with: .color(Mat.paper))
                for s in [-1.0, 1] {       // les deux prises de main
                    let g = CGRect(x: m + (s < 0 ? -62 : 26) * z, y: 3 * z, width: 36 * z, height: 13 * z)
                    ctx.fill(Path(roundedRect: g, cornerRadius: 6 * z), with: .color(Mat.cap))
                    for k in 1..<6 { ctx.fill(Path(CGRect(x: g.minX + CGFloat(k) * 6 * z, y: g.minY + 2 * z, width: 1.5 * z, height: 9 * z)), with: .color(.black)) }
                }
            }
        }
    }

    /// La caisse : bandes de danger, nom peint au pochoir, bornes et fils.
    private struct Crate: View {
        let lit: Bool
        let z: CGFloat
        var body: some View {
            Canvas { ctx, size in
                let box = CGRect(x: 0, y: 38 * z, width: size.width, height: size.height - 38 * z)
                let shape = Path(roundedRect: box, cornerRadius: 4 * z)
                ctx.fill(shape, with: .color(Theme.accent))
                var c = ctx; c.clip(to: shape)
                let band = CGRect(x: 0, y: box.maxY - 12 * z, width: size.width, height: 12 * z)
                c.fill(Path(band), with: .color(Mat.print))
                var x = -12 * z
                while x < size.width {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: band.maxY)); p.addLine(to: CGPoint(x: x + 12 * z, y: band.minY))
                    p.addLine(to: CGPoint(x: x + 20 * z, y: band.minY)); p.addLine(to: CGPoint(x: x + 8 * z, y: band.maxY))
                    c.fill(p, with: .color(Theme.accent)); x += 16 * z
                }
                c.fill(Path(CGRect(x: 0, y: box.minY, width: size.width, height: 2 * z)), with: .color(.white.opacity(0.35)))
                let m = size.width / 2
                c.fill(Path(roundedRect: CGRect(x: m - 10 * z, y: box.minY - 2 * z, width: 20 * z, height: 6 * z), cornerRadius: 2 * z), with: .color(Mat.print))
                for (i, tx) in [16.0, size.width / z - 16].enumerated() {   // les bornes : allumées quand ça part
                    let r = CGRect(x: tx * z - 5 * z, y: box.minY + 14 * z, width: 10 * z, height: 10 * z)
                    c.fill(Path(ellipseIn: r), with: .color(Mat.print))
                    c.fill(Path(ellipseIn: r.insetBy(dx: 2.5 * z, dy: 2.5 * z)), with: .color(lit ? .white : i == 0 ? Mat.rust : Mat.brass))
                }
                ctx.draw(Text("GÉNÉRER").font(Theme.mono(16 * z, .bold)).foregroundColor(Mat.print), at: CGPoint(x: m - 14 * z, y: box.minY + 20 * z))
                ctx.draw(Text("⌘G").font(Theme.mono(10 * z, .bold)).foregroundColor(Mat.print.opacity(0.7)), at: CGPoint(x: m + 40 * z, y: box.minY + 20 * z), anchor: .leading)
            }
        }
    }
}

/// L'explosion : une onde part du détonateur et découvre le nouveau pattern,
/// en gros pixels tramés. Le CHAOS règle la quantité d'éclats.
struct Blast: View {
    let start: Double
    let chaos: Double
    let z: CGFloat
    static let length = 0.55

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40)) { clock in
            // L'instant vient de l'horloge d'animation : c'est lui qui fait redessiner.
            let t = (Meter.now + clock.date.timeIntervalSinceNow - start) / Self.length
            Canvas { ctx, size in
                guard t < 1 else { return }
                let px = max(7, 9 * z), far = hypot(size.width, size.height / 2)
                let front = t * 1.35, edge = 0.10 + 0.22 * chaos
                var cover = Path(), fire = Path(), white = Path()
                for r in 0...Int(size.height / px) {
                    for c in 0...Int(size.width / px) {
                        let x = CGFloat(c) * px, y = CGFloat(r) * px
                        let d = hypot(x, y - size.height * 0.12) / far
                        let k = front - d - (Mat.bayer[(r % 4) * 4 + c % 4] - 0.5) * edge
                        if k > edge { continue }
                        let cell = CGRect(x: x, y: y, width: px, height: px)
                        if k < 0 { cover.addRect(cell) }
                        else if k < edge * 0.35 { white.addRect(cell) }
                        else if Mat.bayer[((r + 2) % 4) * 4 + (c + 1) % 4] > k / edge { fire.addRect(cell) }
                    }
                }
                ctx.fill(cover, with: .color(Theme.bg)); ctx.fill(fire, with: .color(Theme.accent)); ctx.fill(white, with: .color(Mat.paper))
            }
        }
        .allowsHitTesting(false)
    }
}
