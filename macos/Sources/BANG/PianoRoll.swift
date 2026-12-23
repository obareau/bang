import BangCore
import SwiftUI

/// Le rouleau de piano mécanique : un cycle (rendu avec la seed courante)
/// percé dans le papier. La barre de lecture en laiton avance avec le son,
/// et le papier passe d'une bobine à l'autre.
struct PianoRoll: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var play: PlayState

    struct Note: Equatable { var start: Int; var end: Int; var pitch: Int; var vel: Int; var voice: Int; var row = 0 }

    /// Notes et lignes du rouleau. Batterie seule : une ligne par instrument ;
    /// sinon une ligne par demi-ton, pour garder les intervalles.
    static func layout(_ events: [MIDIEvent], voices: [Voice]) -> (notes: [Note], rows: Int, names: [Int: String]) {
        var open: [Int: [(Int, Int, Int)]] = [:]  // clé canal/note → (tick, vel, voix)
        var out: [Note] = []
        var drums = true
        for e in events {
            let key = e.channel << 8 | e.data1
            switch e.kind {
            case .noteOn:
                open[key, default: []].append((e.tick, e.data2, e.voice))
                if voices.indices.contains(e.voice), voices[e.voice].isMelodic { drums = false }
            case .noteOff:
                if var stack = open[key], !stack.isEmpty {
                    let (t, v, vi) = stack.removeFirst()
                    open[key] = stack
                    out.append(Note(start: t, end: e.tick, pitch: e.data1, vel: v, voice: vi))
                }
            case .cc: break
            }
        }
        func label(_ v: Int) -> String { voices.indices.contains(v) ? voices[v].label : "" }
        if drums {
            // Une ligne par voix, la première en haut comme dans la liste.
            let used = Array(Set(out.map(\.voice))).sorted()
            let place = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, used.count - 1 - $0) })
            for i in out.indices { out[i].row = place[out[i].voice] ?? 0 }
            return (out, max(1, used.count), Dictionary(uniqueKeysWithValues: place.map { ($1, label($0)) }))
        }
        let lo = (out.map(\.pitch).min() ?? 36) - 1, hi = (out.map(\.pitch).max() ?? 60) + 1
        for i in out.indices { out[i].row = out[i].pitch - lo }
        let cs = (lo...hi).filter { $0 % 12 == 0 }.map { ($0 - lo, NoteNames.name($0)) }
        return (out, hi - lo + 1, Dictionary(uniqueKeysWithValues: cs))
    }

    var body: some View {
        let (notes, rows, names) = Self.layout(model.preview, voices: model.session.voices)
        let totalTicks = max(1, model.session.params.steps * Renderer.ticksPerStep)
        let selected = model.selectedVoice
        // P-locks : les CC par step des voix synthé (voix ≥ 0 ; les drones sont < 0).
        let plocks = model.preview.filter { $0.kind == .cc && $0.voice >= 0 }
        let showVoice = selected.flatMap { sel in plocks.contains { $0.voice == sel } ? sel : nil }
        let shown = showVoice.map { v in plocks.filter { $0.voice == v } } ?? plocks
        let ccs = Array(Set(shown.map(\.data1))).sorted()
        let pos = model.isPlaying ? (Double(play.step) + 0.5) / Double(max(1, model.session.params.steps)) : 0

        VStack(alignment: .leading, spacing: 4 * z) {
            Text("ROULEAU   ·   \(notes.count) notes"
                 + (shown.isEmpty ? "" : "   ·   p-locks " + ccs.map { "CC\($0)" }.joined(separator: " ")
                    + (showVoice == nil ? " (toutes voix)" : "")))
                .font(Theme.mono(9 * z, .bold)).foregroundStyle(Theme.muted).lineLimit(1)
            HStack(spacing: 0) {
                Spool(full: 1 - pos, z: z).equatable().frame(width: 20 * z)
                ZStack {
                    Paper(notes: notes, rows: rows, names: names, plocks: shown, ccs: ccs, lit: showVoice != nil,
                          selected: selected, totalTicks: totalTicks, z: z).equatable()
                    if model.isPlaying { bar(notes, rows: rows, band: Paper.band(shown.isEmpty, z), totalTicks: totalTicks) }
                }
                Spool(full: pos, z: z).equatable().frame(width: 20 * z)
            }
        }
        .padding(.leading, 14 * z).padding(.trailing, 10 * z).padding(.vertical, 8 * z)
        .background(Mat.plate)
        .accessibilityElement().accessibilityLabel("Rouleau : \(notes.count) notes dans le cycle")
    }

    /// La barre de lecture : les trous qu'elle découvre s'allument.
    private func bar(_ notes: [Note], rows: Int, band: CGFloat, totalTicks: Int) -> some View {
        Canvas { ctx, size in
            let g = Paper.Geometry(size: size, rows: rows, band: band, totalTicks: totalTicks, z: z)
            let from = play.step * Renderer.ticksPerStep, to = from + Renderer.ticksPerStep
            for n in notes where n.start < to && n.end > from {
                ctx.fill(Path(roundedRect: g.hole(n), cornerRadius: min(3 * z, g.rowH / 2)), with: .color(Theme.accent))
            }
            let x = g.x(from + Renderer.ticksPerStep / 2), w = 5 * z
            ctx.fill(Path(CGRect(x: x - w / 2 + 2 * z, y: 0, width: w, height: size.height)), with: .color(.black.opacity(0.22)))
            ctx.fill(Path(CGRect(x: x - w / 2, y: 0, width: w, height: size.height)),
                     with: .linearGradient(Gradient(colors: [Color(hex: 0xF0D79E), Mat.brass, Color(hex: 0x7C5E2A)]),
                                           startPoint: CGPoint(x: x - w / 2, y: 0), endPoint: CGPoint(x: x + w / 2, y: 0)))
        }
        .allowsHitTesting(false)
    }

    /// Le papier et ses trous : redessiné seulement quand le pattern change.
    private struct Paper: View, Equatable {
        let notes: [Note]
        let rows: Int
        let names: [Int: String]
        let plocks: [MIDIEvent]
        let ccs: [Int]
        let lit: Bool
        let selected: Int?
        let totalTicks: Int
        let z: CGFloat

        static func band(_ empty: Bool, _ z: CGFloat) -> CGFloat { empty ? 0 : 30 * z }

        struct Geometry {
            let size: CGSize, rows: Int, band: CGFloat, totalTicks: Int, z: CGFloat
            var edge: CGFloat { 9 * z }             // marges percées pour les picots
            var left: CGFloat { 48 * z }            // les noms, imprimés
            var bottom: CGFloat { size.height - edge - band }
            var rowH: CGFloat { max(0.5, (bottom - edge) / CGFloat(max(1, rows))) }
            func x(_ tick: Int) -> CGFloat { left + (size.width - left) * CGFloat(tick) / CGFloat(max(1, totalTicks)) }
            func y(_ row: Int) -> CGFloat { bottom - CGFloat(row + 1) * rowH }
            func hole(_ n: Note) -> CGRect {
                let h = max(2, min(15 * z, rowH * 0.86) * (0.45 + 0.55 * CGFloat(n.vel) / 127))
                return CGRect(x: x(n.start) + 0.5, y: y(n.row) + (rowH - h) / 2, width: max(2.5, x(n.end) - x(n.start) - 1.5), height: h)
            }
        }

        var body: some View {
            Canvas { ctx, size in
                let g = Geometry(size: size, rows: rows, band: Self.band(plocks.isEmpty, z), totalTicks: totalTicks, z: z)
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Mat.paper))
                if rows <= 16 {
                    for r in 0..<rows where r % 2 == 1 {
                        ctx.fill(Path(CGRect(x: g.left, y: g.y(r), width: size.width, height: g.rowH)), with: .color(Mat.shade.opacity(0.45)))
                    }
                }
                let beats = totalTicks / Renderer.ppq
                for b in 0...max(0, beats) {
                    let bar = b % 4 == 0
                    ctx.fill(Path(CGRect(x: g.x(b * Renderer.ppq), y: g.edge, width: bar ? 1.5 : 0.7, height: size.height - 2 * g.edge)),
                             with: .color(Mat.print.opacity(bar ? 0.45 : 0.18)))
                }
                var px = 5 * z
                while px < size.width {
                    for y in [g.edge / 2, size.height - g.edge / 2] {
                        ctx.fill(Path(ellipseIn: CGRect(x: px - 1.6 * z, y: y - 1.6 * z, width: 3.2 * z, height: 3.2 * z)), with: .color(Mat.print.opacity(0.75)))
                    }
                    px += 13 * z
                }
                for (r, name) in names where g.rowH >= 7 * z || rows > 16 {
                    let sel = selected != nil && notes.contains { $0.row == r && $0.voice == selected } && rows <= 16
                    ctx.draw(Text(name).font(Theme.mono(min(9 * z, max(7 * z, g.rowH * 0.7)), .bold)).foregroundColor(sel ? Color(hex: 0xC2500A) : Mat.print),
                             at: CGPoint(x: 5 * z, y: g.y(r) + g.rowH / 2), anchor: .leading)
                }
                var holes = Path(), mine = Path()
                for n in notes {
                    let p = Path(roundedRect: g.hole(n), cornerRadius: min(3 * z, g.rowH / 2))
                    if n.voice == selected { mine.addPath(p) } else { holes.addPath(p) }
                }
                ctx.fill(holes, with: .color(Mat.print)); ctx.fill(mine, with: .color(Color(hex: 0xC2500A)))
                // Les p-locks, imprimés sous les trous : une barre par valeur, une sous-ligne par CC.
                if g.band > 0 {
                    ctx.fill(Path(CGRect(x: 0, y: g.bottom + 1, width: size.width, height: 0.7)), with: .color(Mat.print.opacity(0.4)))
                    let laneH = (g.band - 3 * z) / CGFloat(max(1, ccs.count)), w = max(1.5, (g.x(Renderer.ticksPerStep) - g.x(0)) * 0.6)
                    for e in plocks {
                        guard let li = ccs.firstIndex(of: e.data1) else { continue }
                        let h = max(1, (laneH - 1) * CGFloat(e.data2) / 127)
                        ctx.fill(Path(CGRect(x: g.x(e.tick), y: g.bottom + 3 * z + CGFloat(li + 1) * laneH - h, width: w, height: h)),
                                 with: .color(lit ? Color(hex: 0xC2500A) : Mat.print.opacity(0.55)))
                    }
                }
            }
        }
    }

    /// Une bobine : son épaisseur de papier suit la lecture.
    private struct Spool: View, Equatable {
        let full: Double
        let z: CGFloat
        var body: some View {
            Canvas { ctx, size in
                let w = size.width * (0.45 + 0.5 * full), r = CGRect(x: (size.width - w) / 2, y: 3 * z, width: w, height: size.height - 6 * z)
                ctx.fill(Path(r), with: .linearGradient(Gradient(colors: [Color(hex: 0x8E877B), Mat.paper, Color(hex: 0x6E675C)]),
                                                        startPoint: CGPoint(x: r.minX, y: 0), endPoint: CGPoint(x: r.maxX, y: 0)))
                for y in [0, size.height - 5 * z] {
                    ctx.fill(Path(roundedRect: CGRect(x: 0, y: y, width: size.width, height: 5 * z), cornerRadius: 1.5 * z), with: .color(Mat.brass))
                }
            }
        }
    }
}

/// À droite du rouleau : ce qui sort vraiment, en son et en MIDI, et le volume.
struct MasterPanel: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 6 * z) {
            HStack(spacing: 6 * z) {
                Dial(meter: model.synth.meter, name: model.internalSynthOn ? "son" : "son muet",
                     marks: [-60, -20, -12, -6, 0].map { (Meter.dbPlace($0), "\(Int(-$0))") }, hot: Meter.dbPlace(-6),
                     place: Meter.dbPlace, text: { $0 <= -60 ? "-∞" : "\(Int($0.rounded())) dB" })
                    .help("Le son du synthé interne, en crête, avant le potard de volume")
                Dial(meter: model.midiMeter, name: "midi",
                     marks: [0, 32, 64, 96, 127].map { (Meter.velPlace($0), "\(Int($0))") }, hot: Meter.velPlace(110),
                     place: Meter.velPlace, text: { $0 <= 0 ? "–" : "\(Int($0.rounded()))" })
                    .help("Vélocité des notes jouées, à chaque frappe")
            }
            .frame(height: 76 * z)
            HStack(spacing: 6 * z) {
                Knob(label: "VOLUME", value: $model.volume, normal: 1).frame(width: 66 * z)
                    .help("Volume du synthé interne. Le MIDI et les exports ne changent pas. Double-clic : 100")
                VStack(alignment: .leading, spacing: 4 * z) {
                    Text("KIT").font(Theme.mono(8.5 * z, .bold)).foregroundStyle(Theme.muted)
                    Segmented(options: DrumKit.allCases, selection: $model.drumKit) { $0.short }
                }
                .help("Batterie du synthé interne (canal 10) : General MIDI, ou 808 / 909 synthétisées")
            }
        }
        .padding(8 * z)
        .background(Mat.plate)
    }
}
