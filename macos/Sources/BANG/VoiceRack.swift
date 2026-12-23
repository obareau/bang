import BangCore
import SwiftUI

struct VoiceRack: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel

    /// Peu de voix : de grands pads ; beaucoup : des rangées serrées.
    private func padHeight(_ height: CGFloat) -> CGFloat {
        let rows = CGFloat(max(1, model.session.voices.filter { !$0.isCC }.count))
        return min(76 * z, max(34 * z, (height - 34 * z) / rows - 11 * z))
    }

    var body: some View {
        GeometryReader { geo in list(padHeight(geo.size.height)) }
            .background(Theme.bg)
    }

    private func list(_ tall: CGFloat) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                GroupBar()
                Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1)
                ForEach(Array(model.session.voices.enumerated()), id: \.offset) { i, v in
                    if v.isCC {
                        CCRow(voice: v)
                    } else {
                        VoiceRow(index: i, voice: v, tall: tall)
                    }
                    Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1)
                }
            }
        }
    }
}

struct CCRow: View {
    @Environment(\.uiScale) private var z
    let voice: Voice
    var body: some View {
        HStack(spacing: 10 * z) {
            Text("CC").font(Theme.mono(10 * z, .bold)).foregroundStyle(Theme.dim).frame(width: 128 * z, alignment: .leading)
            Text(voice.dna).font(Theme.mono(10 * z)).foregroundStyle(Theme.muted)
            Spacer()
            Text("drone · export + live").font(Theme.mono(9 * z)).foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 14 * z)
        .frame(height: 30 * z)
    }
}

struct VoiceRow: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var play: PlayState
    let index: Int
    let voice: Voice
    /// Hauteur des pads : elle suit le nombre de voix.
    let tall: CGFloat
    @StateObject private var draft = Box("")

    private var s: BangSession { model.session }
    private var expanded: Bool { model.selectedVoice == index }
    private var locked: Bool { s.locked.contains(index) }
    private var audible: Bool { s.isAudible(index) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * z) {
            HStack(spacing: 10 * z) {
                Button { model.strike(index) } label: {
                    DrumIcon(instrument: instrument, hit: play.hits[index])
                        .frame(width: min(66 * z, tall * 1.2 + 3 * z), height: min(60 * z, tall + 4 * z))
                        .opacity(audible ? 1 : 0.35)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Taper dessus : \(instrument.name) \(voice.label)")
                .accessibilityLabel("Jouer \(voice.label), \(instrument.name)")

                VStack(alignment: .leading, spacing: 2 * z) {
                    Text(voice.label)
                        .font(Theme.mono(12 * z, .bold))
                        .foregroundStyle(audible ? Theme.ink : Theme.dim)
                        .lineLimit(1)
                    Text(meta)
                        .font(Theme.mono(9 * z))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                .frame(width: 96 * z, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { model.selectedVoice = expanded ? nil : index }

                DNAGrid(dna: voice.dna, babka: voice.isBabka || !DNA.isPlain(voice.dna),
                        playStep: model.isPlaying ? play.step : nil,
                        dimmed: !audible, locked: locked, span: span) { step in
                    model.session.cycleStep(index, step)
                }
                .frame(height: tall)

                HStack(spacing: 4 * z) {
                    toggle("L", on: locked, help: "Verrouiller (protégé de Générer / Varier)") {
                        model.session.toggle(\.locked, index)
                    }
                    toggle("M", on: s.muted.contains(index), help: "Mute") { model.session.toggle(\.muted, index) }
                    toggle("S", on: s.soloed.contains(index), help: "Solo") { model.session.toggle(\.soloed, index) }
                }

                TransformMenu(index: index, voice: voice)
            }

            if expanded { detail }
        }
        .padding(.horizontal, 14 * z)
        .padding(.vertical, 5 * z)
        .background(expanded ? Color(hex: 0x1C1917) : Mat.plate)
        .overlay(alignment: .leading) { if expanded { Rectangle().fill(Theme.accent).frame(width: 3 * z) } }
    }

    /// Largeur commune des grilles, en steps : tous les pads ont la même taille,
    /// et une voix plus courte montre ses reprises en fantôme (polymétrie).
    private var span: Int {
        let lengths = s.voices.filter { !$0.isCC && !$0.isBabka && DNA.isPlain($0.dna) }.map(\.dna.count)
        return max(voice.dna.count, min(32, lengths.max() ?? 1))
    }

    private var instrument: Instrument { Instrument(voice: voice, note: s.renderInput().outputNote(for: voice)) }

    private var meta: String {
        let input = s.renderInput()
        let ch = input.channel(for: voice) + 1
        let note = voice.isMelodic ? "markov" : "n\(input.outputNote(for: voice))"
        let st = s.settings(for: index)
        var tags = ""
        if st.thin > 1 { tags += " ÷\(st.thin)" }
        if st.offset != 0 { tags += " +\(st.offset)" }
        if st.lfo != nil { tags += " ∿" }
        if st.velLane.contains(where: { $0 > 0 }) || st.probLane.contains(where: { $0 > 0 }) { tags += " ▤" }
        return "\(note) · ch\(ch) · \(voice.dna.count)\(tags)"
    }

    private func toggle(_ t: String, on: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(t).frame(width: 12 * z) }
            .buttonStyle(BangButtonStyle(active: on, compact: true))
            .help(help)
    }

    private var settings: VoiceSettings { s.settings(for: index) }

    private func bind(_ kp: WritableKeyPath<VoiceSettings, Double>) -> Binding<Double> {
        Binding(get: { settings[keyPath: kp] },
                set: { v in model.session.updateSettings(index) { $0[keyPath: kp] = v } })
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 8 * z) {
            HStack(spacing: 8 * z) {
                Text("DNA").font(Theme.mono(9 * z)).foregroundStyle(Theme.muted).frame(width: 40 * z, alignment: .leading)
                TextField("x-?↺░ · Babka : [x x] <a b> x(3,8)", text: $draft.value)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(12 * z))
                    .padding(5 * z)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.dim))
                    .onSubmit { model.session.setPattern(index, draft.value) }
                    .onAppear { draft.value = voice.dna }
                    .onChange(of: voice.dna) { new in draft.value = new }
                ForEach(["x", "-", "?", "↺", "░"], id: \.self) { sym in
                    Button(sym) { draft.value += sym }
                        .buttonStyle(BangButtonStyle(compact: true))
                        .help("Insérer \(sym)")
                }
                Button("OK") { model.session.setPattern(index, draft.value) }
                    .buttonStyle(BangButtonStyle(active: true, compact: true))
            }
            StructureRow(index: index, voice: voice)
            if DNA.isPlain(voice.dna) && !voice.isBabka {
                LaneEditor(title: "VÉL", dna: voice.dna, maxValue: 127, values: settings.velLane,
                           ghost: { $0.trigger ? $0.velocity : nil }) { v in
                    model.session.updateSettings(index) { $0.velLane = v }
                }
                LaneEditor(title: "PROB %", dna: voice.dna, maxValue: 100, values: settings.probLane,
                           ghost: { $0.trigger ? Int($0.prob * 100) : nil }) { v in
                    model.session.updateSettings(index) { $0.probLane = v }
                }
                LaneEditor(title: "RATCH", dna: voice.dna, maxValue: 8, values: settings.ratchetLane,
                           ghost: { $0.trigger ? $0.ratchet : nil }) { v in
                    model.session.updateSettings(index) { $0.ratchetLane = v }
                }
                .help("Répétitions par step (1 à 8) — glisser pour dessiner, ⌥ + glisser pour revenir au symbole")
                HStack(spacing: 18 * z) {
                    ParamSlider(label: "DECAY", value: bind(\.ratchetDecay))
                        .help("Chaque répétition d'un ratchet est plus douce (roulement naturel)")
                    ParamSlider(label: "VARIATION", value: bind(\.ratchetVariation))
                        .help("Les répétitions dérivent : vélocité, et hauteur sur la chaîne de Markov pour les voix mélodiques")
                }
            }
            PLockRow(index: index, voice: voice)
            LFORow(index: index)
            HStack(spacing: 18 * z) {
                ParamSlider(label: "DENSITÉ", value: bind(\.density))
                ParamSlider(label: "DROP", value: bind(\.drop))
                ParamSlider(label: "SWING", value: bind(\.swing))
            }
            HStack(spacing: 12 * z) {
                Text("CONDITION").font(Theme.mono(10 * z)).foregroundStyle(Theme.muted)
                PopMenu(compact: true, active: !settings.condition.isEmpty, entries: {
                    TrigCondition.all.map { c in
                        .item(TrigCondition.label(c), checked: settings.condition == c) {
                            model.session.updateSettings(index) { $0.condition = c }
                        }
                    }
                }) { Text(TrigCondition.label(settings.condition)) }
                .frame(width: 110 * z)
                .help("Condition de déclenchement façon Elektron : 1:2 = un cycle sur deux, 1er cycle, FILL…")
                Text("SORTIE").font(Theme.mono(10 * z)).foregroundStyle(Theme.muted)
                PopMenu(compact: true, active: settings.port != nil, entries: {
                    [MenuEntry.item("Sortie générale", checked: settings.port == nil) {
                        model.session.updateSettings(index) { $0.port = nil }
                    }] + model.destinations.map { d in
                        .item(d.name, checked: settings.port == d.id) { model.session.updateSettings(index) { $0.port = d.id } }
                    }
                }) { Text(settings.port.flatMap { id in model.destinations.first { $0.id == id }?.name } ?? (settings.port == nil ? "générale" : "port absent")) .lineLimit(1) }
                .frame(width: 150 * z)
                .help("Envoie cette voix vers son propre appareil MIDI (le port virtuel « BANG! » reçoit toujours tout)")
            }
            HStack(spacing: 12 * z) {
                Text("CANAL").font(Theme.mono(10 * z)).foregroundStyle(Theme.muted)
                PopMenu(compact: true, entries: {
                    [MenuEntry.item("auto (\(voice.defaultChannel() + 1))", checked: settings.channel == nil) {
                        model.session.updateSettings(index) { $0.channel = nil }
                    }] + (0..<16).map { ch in
                        .item("\(ch + 1)", checked: settings.channel == ch) {
                            model.session.updateSettings(index) { $0.channel = ch }
                        }
                    }
                }) { Text(settings.channel.map { "\($0 + 1)" } ?? "auto (\(voice.defaultChannel() + 1))") }
                .frame(width: 110 * z)
                if voice.isMelodic {
                    Text("ACCORD").font(Theme.mono(10 * z)).foregroundStyle(Theme.muted)
                    PopMenu(compact: true, entries: {
                        Chords.all.map { c in
                            .item(c.id, checked: settings.chord == c.id) {
                                model.session.updateSettings(index) { $0.chord = c.id }
                            }
                        }
                    }) { Text(settings.chord) }
                    .frame(width: 90 * z)
                }
                Spacer()
                Text(voice.type).font(Theme.mono(9 * z)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.leading, 18 * z)
    }
}

struct TransformMenu: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel
    let index: Int
    let voice: Voice

    var body: some View {
        let locked = model.session.locked.contains(index)
        Button {
            guard !locked else { return }
            let n = max(1, voice.dna.count)
            let entries: [MenuEntry] = [
                .item("Varier  ~") { apply { DNA.vary($0, rng: Dice()) } },
                .item("Régénérer") { model.session.regen(index) },
                .separator,
                .item("Inverser") { apply(DNA.invert) },
                .item("Rotation →") { apply { DNA.rotate($0, by: 1) } },
                .item("Rotation ←") { apply { DNA.rotate($0, by: -1) } },
                .item("Miroir") { apply(DNA.reverse) },
                .item("Doubler") { apply(DNA.double) },
                .item("Diviser par 2") { apply(DNA.halve) },
                .submenu("Euclide", (1...min(n, 16)).map { k in
                    .item("\(k) / \(n)") { apply { _ in DNA.euclid(n: n, k: k) } }
                }),
                .separator,
                .item("Copier la DNA") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(voice.dna, forType: .string)
                },
                .item("MIDI Learn (jouer le rythme)…") { model.studio.learn(voice: index) },
                .item("Coller la DNA") {
                    if let s = NSPasteboard.general.string(forType: .string) { model.session.setPattern(index, s) }
                },
            ]
            PopMenu<EmptyView>.build(entries).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12 * z, weight: .bold)).frame(width: 18 * z)
        }
        .buttonStyle(BangButtonStyle(compact: true))
        .opacity(locked ? 0.3 : 1)
        .help("Transformations")
    }

    private func apply(_ f: @escaping (String) -> String) {
        model.session.transform(index, f)
    }
}

/// Grille DNA dessinée : une case par step (ou, pour Babka, une case par
/// atome avec sa durée réelle). Clic = fait tourner le symbole.
struct DNAGrid: View {
    @Environment(\.uiScale) private var z
    let dna: String
    let babka: Bool
    let playStep: Int?
    let dimmed: Bool
    let locked: Bool
    var span = 0
    let onTap: (Int) -> Void

    private var cells: [(cell: DNACell, sym: Character, width: Double)] {
        if babka {
            return Babka.parse(dna, cycle: 0).map { st in
                let sym: Character = !st.cell.trigger ? "-" : st.cell.ratchet > 1 ? "↺" :
                    st.cell.jitter > 0 ? "░" : st.cell.prob < 1 ? "?" : "x"
                return (st.cell, sym, st.duration)
            }
        }
        return dna.map { (DNA.cell($0), $0, 1.0) }
    }

    var body: some View {
        let cells = self.cells
        let total = max(1e-9, cells.reduce(0) { $0 + $1.width })
        let shown = babka ? total : max(total, Double(span))
        GeometryReader { geo in
            Canvas { ctx, size in
                guard !cells.isEmpty else { return }
                let unit = size.width / shown
                let gap: CGFloat = unit > 14 ? 3 * z : unit > 8 ? 2 : 1
                // Position de lecture dans le pattern (en steps)
                var playPos: Double? = nil
                if let p = playStep { playPos = Double(p).truncatingRemainder(dividingBy: total) }
                var x = 0.0
                var unitCount = 0.0
                for c in cells {
                    let w = c.width * unit
                    let rect = CGRect(x: x + gap / 2, y: 2, width: max(1, w - gap), height: size.height - 7 * z)
                    let isPlay = playPos.map { $0 >= unitCount - 1e-9 && $0 < unitCount + c.width - 1e-9 } ?? false
                    draw(&ctx, c.sym, rect, play: isPlay, beat: Int(unitCount) / 4 % 2 == 0)
                    // Un voyant sous le premier pad de chaque temps ; il s'allume au passage.
                    if babka ? isPlay : Int(unitCount) % 4 == 0 || isPlay {
                        ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: size.height - 2.5 * z, width: rect.width, height: 2 * z), cornerRadius: z),
                                 with: .color(isPlay ? Theme.accent : Theme.dim))
                    }
                    x += w
                    unitCount += c.width
                }
                // Les reprises d'une voix courte, en fantôme.
                var ghost = ctx
                ghost.opacity = 0.28
                var i = cells.count
                while !babka, i < Int(shown) {
                    let c = cells[i % cells.count]
                    draw(&ghost, c.sym, CGRect(x: CGFloat(i) * unit + gap / 2, y: 2, width: max(1, unit - gap), height: size.height - 7 * z), play: false, beat: i / 4 % 2 == 0)
                    if i % 4 == 0 {
                        ctx.fill(Path(CGRect(x: CGFloat(i) * unit + gap / 2, y: size.height - 2.5 * z, width: max(1, unit - gap), height: 2 * z)), with: .color(Theme.line))
                    }
                    i += 1
                }
            }
            .opacity(dimmed ? 0.35 : 1)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { v in
                guard !babka, !locked, !cells.isEmpty else { return }
                let idx = Int(v.location.x / (geo.size.width / shown))
                if idx >= 0 && idx < Int(shown) { onTap(idx % cells.count) }
            })
        }
        .help(babka ? "Pattern Babka — édition via le champ DNA (clic sur le nom)" :
                      "Clic : - → x → ? → ↺ → ░. Pads pâles : la voix est plus courte, elle recommence.")
    }

    /// Un pad en caoutchouc : clair s'il frappe, sombre s'il se tait.
    private func draw(_ ctx: inout GraphicsContext, _ sym: Character, _ r: CGRect, play: Bool, beat: Bool) {
        let radius = min(3.5 * z, r.width / 4), h = r.height - 3 * z
        let on = sym != "-", press = play ? 2 * z : 0
        let face = CGRect(x: r.minX, y: r.minY + press, width: r.width, height: h), top = Path(roundedRect: face, cornerRadius: radius)
        let light = play ? Theme.accent : Mat.paper, dark = beat ? Color(hex: 0x37322E) : Color(hex: 0x26221F)
        // La tranche, qu'on ne voit plus quand le pad est enfoncé.
        ctx.fill(Path(roundedRect: CGRect(x: r.minX, y: r.minY + 3 * z, width: r.width, height: h), cornerRadius: radius),
                 with: .color(on ? (play ? Mat.rust : Color(hex: 0x8E877B)) : .black))
        ctx.fill(top, with: .color(sym == "x" ? light : on ? Color(hex: 0x4A433D) : dark))
        var c = ctx; c.clip(to: top)
        switch sym {
        case "?":        // une chance sur deux : à moitié plein
            c.fill(Path(CGRect(x: face.minX, y: face.midY, width: face.width, height: face.height / 2)), with: .color(light))
        case "↺":        // trois frappes
            let gap = max(1, face.width * 0.08), w = (face.width - 4 * gap) / 3
            for k in 0..<3 {
                c.fill(Path(roundedRect: CGRect(x: face.minX + gap + CGFloat(k) * (w + gap), y: face.minY + 2.5 * z, width: w, height: face.height - 5 * z), cornerRadius: min(1.5 * z, w / 3)), with: .color(light))
            }
        case "░":        // hors du temps : tramé
            let px = max(1.5, 2 * z)
            var dots = Path()
            for row in 0...Int(face.height / px) { for col in 0...Int(face.width / px) where (row + col) % 2 == 0 {
                dots.addRect(CGRect(x: face.minX + CGFloat(col) * px, y: face.minY + CGFloat(row) * px, width: px, height: px))
            } }
            c.fill(dots, with: .color(light))
        default: break
        }
        c.fill(Path(CGRect(x: face.minX, y: face.minY, width: face.width, height: 1)), with: .color(.white.opacity(on ? 0.5 : 0.10)))
        if play && !on { ctx.stroke(top, with: .color(Theme.accent), lineWidth: 1.5) }
        if r.width >= 26 * z, sym == "?" {
            ctx.draw(Text("?").font(Theme.mono(9 * z, .bold)).foregroundColor(light), at: CGPoint(x: face.midX, y: face.minY + face.height * 0.26))
        }
    }
}

/// En tête de la liste : mute / solo par groupe de voix.
struct GroupBar: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 14 * z) {
            Text("GROUPES").font(Theme.mono(9 * z, .bold)).foregroundStyle(Theme.accent)
            ForEach(AppModel.VoiceGroup.allCases, id: \.self) { g in
                let count = model.groupIndices(g).count
                HStack(spacing: 4 * z) {
                    Text("\(g.rawValue) \(count)").font(Theme.mono(9 * z)).foregroundStyle(count > 0 ? Theme.muted : Theme.dim)
                    Button { model.toggleGroup(g, solo: false) } label: { Text("M") }
                        .buttonStyle(BangButtonStyle(active: model.groupState(g, solo: false), compact: true))
                    Button { model.toggleGroup(g, solo: true) } label: { Text("S") }
                        .buttonStyle(BangButtonStyle(active: model.groupState(g, solo: true), compact: true))
                }
                .disabled(count == 0)
                .opacity(count == 0 ? 0.4 : 1)
            }
            Spacer()
        }
        .padding(.horizontal, 14 * z)
        .frame(height: 30 * z)
        .help("Mute / solo collectif : batterie, voix mélodiques, voix synthés (Volca, MicroFreak)")
    }
}

/// P-locks d'une voix : pistes CC (générées ou ajoutées), tirage aléatoire borné.
struct PLockRow: View {
    @Environment(\.uiScale) private var z
    @EnvironmentObject var model: AppModel
    let index: Int
    let voice: Voice
    @StateObject private var density = Box(0.5)
    @StateObject private var lo = Box(20.0)
    @StateObject private var hi = Box(110.0)

    static let commonCC: [(Int, String)] = [
        (1, "Modulation"), (7, "Volume"), (10, "Pan"), (11, "Expression"), (71, "Résonance"),
        (74, "Cutoff"), (91, "Reverb"), (93, "Chorus"),
    ]

    var body: some View {
        let generated = index < model.session.plocks.count ? model.session.plocks[index] : []
        let added = model.session.settings(for: index).ccLanes
        let lanes = generated.map { ($0, false) } + added.map { ($0, true) }
        VStack(alignment: .leading, spacing: 6 * z) {
            HStack(spacing: 8 * z) {
                Text("P-LOCKS").font(Theme.mono(10 * z)).foregroundStyle(Theme.muted)
                ForEach(Array(lanes.enumerated()), id: \.offset) { _, item in
                    let (pl, removable) = item
                    HStack(spacing: 3 * z) {
                        Text("CC\(pl.cc) \(pl.name)").font(Theme.mono(9 * z))
                            .foregroundStyle(pl.values.contains { $0 != nil } ? Theme.ink : Theme.dim)
                        if removable {
                            Button { model.session.removeCCLane(index, cc: pl.cc) } label: { Text("×") }
                                .buttonStyle(BangButtonStyle(compact: true))
                        }
                    }
                }
                PopMenu(compact: true, entries: {
                    PLockRow.commonCC.map { cc, name in
                        .item("CC\(cc) \(name)") { model.session.addCCLane(index, cc: cc, name: name) }
                    }
                }) { Text("+ CC") }
                .frame(width: 70 * z)
                .help("Ajoute une piste CC à cette voix (gardée d'une génération à l'autre)")
                Spacer()
            }
            if !lanes.isEmpty {
                HStack(spacing: 14 * z) {
                    ParamSlider(label: "DENSITÉ", value: $density.value)
                    ParamSlider(label: "MIN", value: $lo.value, range: 0...127, format: "%.0f")
                    ParamSlider(label: "MAX", value: $hi.value, range: 0...127, format: "%.0f")
                    Button("TIRER") {
                        model.session.randomizePlocks(index, density: density.value, lo: Int(lo.value), hi: Int(hi.value), rng: Dice())
                    }
                    .buttonStyle(BangButtonStyle(active: true, compact: true))
                    .help("Tire de nouvelles valeurs entre MIN et MAX, sur une proportion DENSITÉ des steps")
                    Button("EFFACER") { model.session.clearPlocks(index) }
                        .buttonStyle(BangButtonStyle(compact: true))
                }
            }
        }
    }
}
