import AVFoundation
import AudioToolbox
import CoreMIDI
import BangCore
import Foundation

/// Sortie CoreMIDI : un port virtuel « BANG! » (visible dans Ableton, Logic,
/// SuperCollider…) + envoi direct vers une destination matérielle choisie.
final class MIDIOut: @unchecked Sendable {
    struct Destination: Identifiable, Hashable {
        let id: MIDIUniqueID
        let name: String
    }

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var source = MIDIEndpointRef()
    private let lock = NSLock()
    private var destination: MIDIEndpointRef = 0
    private var virtualEnabled = true
    var onSetupChanged: (() -> Void)?

    init() {
        MIDIClientCreateWithBlock("BANG!" as CFString, &client) { [weak self] notif in
            if notif.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.onSetupChanged?() }
            }
        }
        MIDIOutputPortCreate(client, "BANG! out" as CFString, &port)
        MIDISourceCreateWithProtocol(client, "BANG!" as CFString, ._1_0, &source)
    }

    static func destinations() -> [Destination] {
        (0..<MIDIGetNumberOfDestinations()).compactMap { i in
            let ep = MIDIGetDestination(i)
            var uid: MIDIUniqueID = 0
            MIDIObjectGetIntegerProperty(ep, kMIDIPropertyUniqueID, &uid)
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &name)
            guard let n = name?.takeRetainedValue() as String? else { return nil }
            return Destination(id: uid, name: n)
        }
    }

    func select(_ uid: MIDIUniqueID?) {
        var ep: MIDIEndpointRef = 0
        if let uid {
            var type: MIDIObjectType = .other
            var obj: MIDIObjectRef = 0
            if MIDIObjectFindByUniqueID(uid, &obj, &type) == noErr, type == .destination { ep = obj }
        }
        lock.lock(); destination = ep; lock.unlock()
    }

    func setVirtual(_ on: Bool) {
        lock.lock(); virtualEnabled = on; lock.unlock()
    }

    /// Destination CoreMIDI correspondant à un identifiant unique (port par voix).
    static func endpoint(_ uid: MIDIUniqueID) -> MIDIEndpointRef? {
        var obj: MIDIObjectRef = 0
        var type: MIDIObjectType = .other
        guard MIDIObjectFindByUniqueID(uid, &obj, &type) == noErr, type == .destination else { return nil }
        return obj
    }

    /// `to` : destination propre à une voix (remplace la destination générale ;
    /// le port virtuel reçoit toujours tout).
    func send(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, to specific: MIDIEndpointRef? = nil) {
        lock.lock()
        let dest = specific ?? destination, virt = virtualEnabled
        lock.unlock()
        guard dest != 0 || virt else { return }
        // UMP MIDI 1.0 channel voice (message type 0x2, groupe 0)
        var word: UInt32 = 0x2000_0000 | UInt32(status) << 16 | UInt32(d1 & 0x7F) << 8 | UInt32(d2 & 0x7F)
        var list = MIDIEventList()
        withUnsafeMutablePointer(to: &list) { lp in
            let pk = MIDIEventListInit(lp, ._1_0)
            _ = MIDIEventListAdd(lp, MemoryLayout<MIDIEventList>.size, pk, 0, 1, &word)
            if dest != 0 { MIDISendEventList(port, dest, lp) }
            if virt { MIDIReceivedEventList(source, lp) }
        }
    }
}

/// Entrée MIDI pour la synchro : écoute une source CoreMIDI et transmet les
/// messages temps réel (Clock F8, Start FA, Continue FB, Stop FC) avec leur
/// horodatage converti dans l'horloge de `Player.now()`.
final class MIDIClockIn: @unchecked Sendable {
    struct Source: Identifiable, Hashable {
        let id: MIDIUniqueID
        let name: String
    }

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var connected: MIDIEndpointRef = 0
    private let timebase: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t
    }()
    /// (statut F8/FA/FB/FC, instant en secondes) — appelé sur le thread CoreMIDI.
    var onRealtime: (@Sendable (UInt8, Double) -> Void)?
    /// Note-on reçue (note, vélocité, instant) — pour le MIDI Learn.
    var onNoteOn: (@Sendable (Int, Int, Double) -> Void)?

    init() {
        MIDIClientCreateWithBlock("BANG! sync" as CFString, &client) { _ in }
        MIDIInputPortCreateWithProtocol(client, "BANG! clock in" as CFString, ._1_0, &port) { [weak self] list, _ in
            self?.receive(list)
        }
    }

    /// Sources disponibles, sans le port virtuel de BANG! lui-même.
    static func sources() -> [Source] {
        (0..<MIDIGetNumberOfSources()).compactMap { i in
            let ep = MIDIGetSource(i)
            var uid: MIDIUniqueID = 0
            MIDIObjectGetIntegerProperty(ep, kMIDIPropertyUniqueID, &uid)
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &name)
            guard let n = name?.takeRetainedValue() as String?, n != "BANG!" else { return nil }
            return Source(id: uid, name: n)
        }
    }

    func connect(_ uid: MIDIUniqueID?) {
        if connected != 0 { MIDIPortDisconnectSource(port, connected); connected = 0 }
        guard let uid else { return }
        var obj: MIDIObjectRef = 0
        var type: MIDIObjectType = .other
        guard MIDIObjectFindByUniqueID(uid, &obj, &type) == noErr, type == .source else { return }
        if MIDIPortConnectSource(port, obj, nil) == noErr { connected = obj }
    }

    private func seconds(_ hostTime: MIDITimeStamp) -> Double {
        guard hostTime != 0 else { return Player.now() }
        let ns = Double(hostTime) * Double(timebase.numer) / Double(timebase.denom)
        return ns / 1e9
    }

    private func receive(_ list: UnsafePointer<MIDIEventList>) {
        let handler = onRealtime, noteHandler = onNoteOn
        list.unsafeSequence().forEach { packet in
            let t = seconds(packet.pointee.timeStamp)
            let words = packet.words()
            for w in words {
                switch w >> 28 {
                case 0x1:                                   // UMP « system » : temps réel
                    let status = UInt8((w >> 16) & 0xFF)
                    if [0xF8, 0xFA, 0xFB, 0xFC].contains(status) { handler?(status, t) }
                case 0x2:                                   // UMP MIDI 1.0 : messages de canal
                    let status = UInt8((w >> 16) & 0xF0)
                    let note = Int((w >> 8) & 0x7F), vel = Int(w & 0x7F)
                    if status == 0x90 && vel > 0 { noteHandler?(note, vel, t) }
                default:
                    break
                }
            }
        }
    }
}

/// Synthé General MIDI intégré (DLS d'Apple) — pour entendre BANG! sans
/// aucun matériel. Multitimbral : canal 10 = batterie, autres canaux = GM.
final class InternalSynth: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let synth: AVAudioUnitMIDIInstrument
    private let reverb = AVAudioUnitReverb()
    /// Tout le son interne y passe avant le volume : c'est là que le vumètre écoute.
    private let bus = AVAudioMixerNode()
    let meter = Meter(floor: -60, fall: 45)
    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }
    private let drums: DrumSynth
    private var drumNode: AVAudioSourceNode!
    private let lock = NSLock()
    private var _kit: DrumKit = .tr808
    private(set) var running = false

    /// Canal batterie (0-based) : ses notes vont à la 808/909 synthétisée
    /// quand ce kit est choisi, sinon au kit General MIDI.
    static let drumChannel: UInt8 = 9

    var kit: DrumKit {
        get { lock.lock(); defer { lock.unlock() }; return _kit }
        set {
            lock.lock(); _kit = newValue; lock.unlock()
            drums.allOff()
            synth.sendMIDIEvent(0xB0 | Self.drumChannel, data1: 123, data2: 0)
        }
    }

    /// Programmes GM par canal (0-based), alignés sur Voice.defaultChannel.
    static let programs: [Int: UInt8] = [
        0: 38,   // Synth Bass 1   — basses / Bass ♩
        1: 80,   // Square Lead    — Markov
        2: 81,   // Saw Lead       — KSP Lead
        3: 33,   // Finger Bass    — KSP Bass
        4: 89,   // Warm Pad       — KSP Chord
        5: 4,    // E.Piano        — KSP Arp
        6: 118,  // Synth Drum     — Volca Kick
        7: 5,    // E.Piano 2 (FM) — Volca FM
        8: 87,   // Bass + Lead    — MicroFreak
    ]

    init() {
        let desc = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice,
                                             componentSubType: kAudioUnitSubType_DLSSynth,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        synth = AVAudioUnitMIDIInstrument(audioComponentDescription: desc)
        reverb.loadFactoryPreset(.mediumRoom)
        reverb.wetDryMix = 14
        engine.attach(synth)
        engine.attach(reverb)
        engine.connect(synth, to: reverb, format: nil)
        engine.attach(bus)
        engine.connect(reverb, to: bus, format: nil)
        engine.connect(bus, to: engine.mainMixerNode, format: nil)

        // Batterie électro : nœud source rendu par DrumSynth, sans réverbe (sec).
        let sr = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = sr > 0 ? sr : 48_000
        let drums = DrumSynth(sampleRate: rate)
        self.drums = drums
        let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        drumNode = AVAudioSourceNode(format: mono) { _, _, frames, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            guard let first = buffers.first, let data = first.mData else { return noErr }
            let out = data.assumingMemoryBound(to: Float.self)
            drums.render(out, count: Int(frames))
            for b in buffers.dropFirst() {
                b.mData?.copyMemory(from: data, byteCount: Int(b.mDataByteSize))
            }
            return noErr
        }
        engine.attach(drumNode)
        engine.connect(drumNode, to: bus, format: mono)
        // Équilibrage avec le synthé GM (mesuré avec BANG_SELFTEST_AUDIO).
        drums.gain = 0.5
        drumNode.volume = 0.6
        // Crêtes par tranches de 20 ms : l'aiguille avance à chaque image, pas une fois par bloc.
        let meter = self.meter
        bus.installTap(onBus: 0, bufferSize: 1024, format: nil) { buf, _ in
            guard let ch = buf.floatChannelData else { return }
            let n = Int(buf.frameLength), sr = buf.format.sampleRate, slice = max(1, Int(sr / 50)), t0 = Meter.now
            for from in stride(from: 0, to: n, by: slice) {
                var peak: Float = 0
                for c in 0..<Int(buf.format.channelCount) { for i in from..<min(n, from + slice) { peak = max(peak, abs(ch[c][i])) } }
                if peak > 0.001 { meter.hit(Double(20 * log10(peak)), at: t0 + Double(from) / sr) }
            }
        }
    }

    func start() {
        guard !running else { return }
        do {
            try engine.start()
            running = true
            for (ch, prog) in Self.programs { synth.sendProgramChange(prog, onChannel: UInt8(ch)) }
        } catch {
            NSLog("BANG! synthé interne indisponible : \(error)")
        }
    }

    func stop() {
        guard running else { return }
        drums.allOff()
        engine.stop()
        running = false
    }

    func send(_ status: UInt8, _ d1: UInt8, _ d2: UInt8) {
        guard running else { return }
        let kit = self.kit
        if kit != .gm && status & 0x0F == Self.drumChannel {
            switch status & 0xF0 {
            case 0x90: drums.trigger(note: Int(d1), velocity: Int(d2), kit: kit)
            case 0xB0 where d1 == 123 || d1 == 120: drums.allOff()
            default: break  // note-off : sons percussifs, ils s'éteignent seuls
            }
            return
        }
        synth.sendMIDIEvent(status, data1: d1, data2: d2)
    }

    /// Diagnostic : mesure crête et RMS de la sortie pendant `seconds`.
    func measure(seconds: Double, done: @escaping (Float, Float) -> Void) {
        let mixer = engine.mainMixerNode
        let lock = NSLock()
        var peak: Float = 0, sum: Double = 0, n = 0
        mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { buf, _ in
            guard let ch = buf.floatChannelData?[0] else { return }
            lock.lock()
            for i in 0..<Int(buf.frameLength) {
                let x = ch[i]
                peak = max(peak, abs(x)); sum += Double(x * x); n += 1
            }
            lock.unlock()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            mixer.removeTap(onBus: 0)
            lock.lock(); let rms = n > 0 ? Float((sum / Double(n)).squareRoot()) : 0; let p = peak; lock.unlock()
            done(p, rms)
        }
    }

    /// Joue un son de la batterie (pré-écoute depuis le menu).
    func audition(note: UInt8 = 36) {
        start()
        send(0x90 | Self.drumChannel, note, 110)
    }
}

/// Aiguillage des voix vers leur port MIDI dédié (multi-port). Mis à jour à
/// chaque changement de session, lu depuis le thread de l'horloge.
final class PortRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var byVoice: [Int: MIDIEndpointRef] = [:]

    func update(_ map: [Int: MIDIEndpointRef]) { lock.lock(); byVoice = map; lock.unlock() }

    func endpoint(for voice: Int) -> MIDIEndpointRef? {
        lock.lock(); defer { lock.unlock() }; return byVoice[voice]
    }

    /// Toutes les destinations dédiées (pour diffuser les relâchements à l'arrêt).
    var all: [MIDIEndpointRef] { lock.lock(); defer { lock.unlock() }; return Array(Set(byVoice.values)) }
}
