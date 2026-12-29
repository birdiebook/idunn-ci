import Foundation
import HeartRate

/// METOD M48 · BESLUT B61
/// Pulsen i realtid ur bandets eget protokoll: paket av typ 40 (REALTIME_DATA)
/// som bandet skickar på Whoops karakteristiker medan TOGGLE_REALTIME_HR (3)
/// är på. Det är Whoop-appens väg under ett träningspass, och den kräver varken
/// Whoop-appen eller "Broadcast Heart Rate" (2A37).
///
/// **Mätt på bandet (METOD M48, BESLUT B118):** paketet är 20 byte långt (inre del) och har inte historikens
/// posthuvud. Pulsen ligger i **i8** (u8, bpm); talen bakom mätningen står i METOD M48. Den tidigare platsen i17
/// (Whoop 4:s, antagen) bar aldrig en puls. Bandets sekund ligger i **i2** (u32 LE), antalet slag i **i9** (0–4) och
/// slagen från **i10** (u16 LE, ms), samma tal som historikens post för samma sekund (**mätt**, BESLUT B201).
public enum RealtimePulse {
    public static let packetType: UInt8 = 40
    /// METOD M48. Pulsens plats (inre offset). **mätt**.
    public static let bpmOffset = 8
    /// METOD M48. Bandets sekund, antalet slag och det första slaget. **mätt**.
    public static let timeOffset = 2
    public static let countOffset = 9
    public static let beatsOffset = 10
    /// METOD M48. Så många slag ryms, som i historiken.
    public static let maxBeats = 4
    /// METOD M48. **antagande**: en puls utanför är inte en puls (ingen kontakt).
    public static let bpmRange = 25...230

    /// Pulsen ur ett helt paket av typ 40, eller `nil` om paketet inte är det
    /// eller pulsen inte är rimlig. Slagen är tomma när antalet inte är 0–4 eller paketet är för kort för dem.
    public static func measurement(inner: [UInt8]) -> HeartRateMeasurement? {
        guard inner.count > bpmOffset, inner[0] == packetType else { return nil }
        let bpm = Int(inner[bpmOffset])
        guard bpmRange.contains(bpm) else { return nil }
        func u16(_ i: Int) -> Int { Int(inner[i]) | Int(inner[i + 1]) << 8 }
        var slag: [Double] = []
        if inner.count > countOffset {
            let n = Int(inner[countOffset])
            if n <= maxBeats, inner.count >= beatsOffset + 2 * n {
                slag = (0..<n).map { (k: Int) -> Double in Double(u16(beatsOffset + 2 * k)) }
            }
        }
        let tid: Int = u16(timeOffset) | u16(timeOffset + 2) << 16
        return HeartRateMeasurement(bpm: bpm, rrMilliseconds: slag, bandTime: tid > 0 ? tid : nil)
    }
}

/// METOD M48 · BESLUT B61
/// Passets puls ur bandet: en tillståndsmaskin utan Bluetooth och utan klocka,
/// som `ImuControl`. Appen matar in tider, hela ramar och misslyckade
/// skrivningar och utför det maskinen svarar (`Action`).
///
/// - **Start:** TOGGLE_REALTIME_HR (3) `01`. Kommer ingen puls inom
///   `resendAfter` skickas startet igen, högst `maxStartsWithoutPulse` gånger i
///   rad; en puls nollställer räkningen. Samma regel tar upp strömmen när den
///   tystnat mitt i passet (till exempel efter en återanslutning). Efter de
///   tre försöken skickas startet glesare (`slowRetryAfter`) så länge passet
///   går, om bandet inte sagt nej (BESLUT B116): ett band som var borta eller
///   upptaget vid Start får en ny chans senare i passet.
/// - **Stopp:** 3 `00`, gjort om högst `maxStopAttempts` gånger om skrivningen
///   misslyckas. Appen stoppar vid passets slut, när den avslutas
///   (`flushStop`) och, om den dog under ett pass, vid nästa start
///   (`stopAtStart`): då har iOS väckt appen för bandets notiser, så strömmen
///   står inte på länge.
/// - **Inget skydd mot andras ström:** startar Whoop-appen sin egen
///   realtidspuls (ett pass där) lämnas den i fred. Typ 40 utan pass blir
///   ingen puls.
///
/// - **Märkena (BESLUT B116, METOD M67):** varje steg på vägen lämnar ett märke
///   i sidofilen, så att ett pass utan puls går att förklara ur en export utan
///   att någon läser mätvärden: `puls-skrev på|av <sekvens>`, `puls-skrivfel
///   på|av`, `puls-svar <r>`, `puls-svar saknas`, `puls-ram <inre längd>` (första
///   paketet av typ 40), `puls-ram trasig`, `puls-orimlig` (första paketet utan
///   rimlig puls på platsen), `puls-första`, `puls-ingen` och vid stoppet
///   `puls-slut r<ramar> p<pulser> t<trasiga>`. Bara antal, längder och koder.
///
/// Maskinen räknar ramar och svar; pulsen går bara till passet (`.pulse`).
public struct PulseControl: Sendable {
    public struct Config: Equatable, Sendable {
        /// goose: 0,25 s mellan kommandona. **antagande** att det räcker.
        public var commandSpacing: TimeInterval = 0.25
        /// **antagande**. Ingen puls så här länge efter ett start (eller efter
        /// förra pulsen) medan passet vill ha puls: startet skickas igen.
        public var resendAfter: TimeInterval = 10
        /// **antagande**. Så många start i rad utan puls innan maskinen slutar
        /// försöka (passet kan ändå få puls från 2A37, BESLUT B58).
        public var maxStartsWithoutPulse = 3
        /// METOD M67 · BESLUT B116. **antagande**. Efter de försöken: ett start så här glest
        /// så länge passet går och bandet inte sagt nej.
        public var slowRetryAfter: TimeInterval = 60
        /// **antagande**. Ett svar som inte kommit så här länge räknas som uteblivet.
        public var commandTimeout: TimeInterval = 10
        /// **antagande**. Ny skrivning efter en misslyckad.
        public var retryDelay: TimeInterval = 2
        /// **antagande**. Så många gånger skrivs stoppet innan maskinen ger upp.
        public var maxStopAttempts = 5
        /// Första sekvensen; skild från hämtningens (1) och IMU-provets (101).
        public var firstSequence: UInt8 = 201
        public init() {}
    }

    public enum StopReason: String, Equatable, Sendable {
        /// Passet är färdigt.
        case done = "klar"
        /// Appen dog under ett pass; stoppet skickas vid nästa start.
        case restart = "omstart"
        /// Appen avslutas.
        case terminate = "avslut"
    }

    public enum Phase: Equatable, Sendable {
        case off, on
        case stopping(StopReason)
    }

    public enum Action: Equatable, Sendable {
        /// Skriv kommandot till `…0002` (med svar), genom `BandSender`.
        case write(WhoopCommand)
        /// Ett märke i dygnets sidofil (`puls-start`, `puls-stopp <orsak>`, `puls-svar <r>` …).
        case mark(String)
        /// En puls till passet.
        case pulse(HeartRateMeasurement)
    }

    /// Bara antal och tider.
    public struct Progress: Equatable, Sendable {
        public var startedAt: Date?
        public var stoppedAt: Date?
        /// Startkommandon som skrivits.
        public var starts = 0
        /// Paket av typ 40 med rätt CRC32 medan passet ville ha puls.
        public var frames = 0
        /// Av dem: med en rimlig puls.
        public var pulses = 0
        /// Typ 40 med fel CRC32.
        public var corruptFrames = 0
        public var lastPulseAt: Date?
        /// Bandets svar på startet (1 = lyckat), i ordning; `nil` = inget svar i tid.
        public var startResults: [UInt8?] = []
        public init() {}
    }

    private enum Step: Equatable, Sendable { case on, off }

    public private(set) var phase: Phase = .off
    public private(set) var progress = Progress()
    public let config: Config

    private var queue: [Step] = []
    private var nextWriteAt: Date
    private var lastStep: Step?
    private var lastStartAt: Date?
    private var startsWithoutPulse = 0
    private var stopAttempts = 0
    private var awaiting: [(command: WhoopCommand, sentAt: Date)] = []
    private var nextSequence: UInt8
    private var gaveUpMarked = false
    /// Bandet svarade annat än 1 på startet: inga fler försök i det här passet.
    private var refused = false
    /// BESLUT B116. Märken som skrivs en gång per pass.
    private var marked: Set<String> = []

    /// `stopAtStart`: appen dog under ett pass (sparat i appen). Stoppet läggs
    /// i kön direkt och skrivs när bandet går att skriva till.
    public init(now: Date, config: Config = Config(), stopAtStart: Bool = false) {
        self.config = config
        nextWriteAt = now
        nextSequence = config.firstSequence
        if stopAtStart {
            phase = .stopping(.restart)
            queue = [.off]
        }
    }

    /// Passet vill ha puls, eller stoppet väntar. Appen sparar det, så att en
    /// omstart vet att stoppet ska skickas (`stopAtStart`).
    public var isArmed: Bool { phase != .off }

    /// Något väntar på att skrivas: appen ser till att skrivkarakteristiken finns.
    public var wantsWrite: Bool { !queue.isEmpty }

    // MARK: Indata

    /// Passet vill ha puls. Från av, eller mitt i ett stopp (ett pass som tas upp igen efter
    /// en omstart): stoppet släpps och startet skickas i stället.
    public mutating func start(now: Date) -> [Action] {
        guard phase != .on else { return [] }
        progress = Progress()
        progress.startedAt = now
        phase = .on
        startsWithoutPulse = 0
        gaveUpMarked = false
        refused = false
        marked = []
        lastStartAt = nil
        queue = [.on]
        nextWriteAt = max(nextWriteAt, now)
        return [.mark("puls-start")]
    }

    /// Passet behöver inte längre puls. Ett stopp som redan pågår görs inte om.
    public mutating func stop(now: Date, reason: StopReason) -> [Action] {
        if case .stopping = phase { return [] }
        if phase == .off && reason != .restart { return [] }
        var ut: [Action] = [.mark("puls-stopp " + reason.rawValue)]
        // BESLUT B116. Vad passet fick, i antal: ramar av typ 40, av dem med rimlig puls, och trasiga.
        if phase == .on { ut.append(.mark(summaryMark)) }
        phase = .stopping(reason)
        stopAttempts = 0
        queue = [.off]
        nextWriteAt = max(nextWriteAt, now)
        return ut
    }

    /// Klockan, gärna fyra gånger i sekunden medan `isArmed`. `canWrite`: bandet
    /// är anslutet, skrivkarakteristiken funnen och ingen hämtning pågår.
    public mutating func tick(now: Date, canWrite: Bool) -> [Action] {
        var ut: [Action] = expireResponses(now: now)
        if phase == .on, queue.isEmpty, canWrite, let s = lastStartAt {
            let senast = max(s, progress.lastPulseAt ?? .distantPast)
            if now.timeIntervalSince(senast) >= config.resendAfter {
                if startsWithoutPulse < config.maxStartsWithoutPulse {
                    queue = [.on]
                } else {
                    if !gaveUpMarked {
                        gaveUpMarked = true
                        ut.append(.mark("puls-ingen"))
                    }
                    // BESLUT B116. Glesa försök så länge passet går, om bandet inte sagt nej.
                    if !refused, now.timeIntervalSince(senast) >= config.slowRetryAfter { queue = [.on] }
                }
            }
        }
        guard canWrite, !queue.isEmpty, now >= nextWriteAt else { return ut }
        let step = queue.removeFirst()
        let c = command(for: step)
        awaiting.append((c, now))
        lastStep = step
        nextWriteAt = now.addingTimeInterval(config.commandSpacing)
        switch step {
        case .on:
            progress.starts += 1
            startsWithoutPulse += 1
            lastStartAt = now
        case .off:
            stopAttempts += 1
        }
        // BESLUT B116. Märket före skrivningen: appen avbryter åtgärderna om skrivningen inte går.
        ut.append(.mark(writeMark(c)))
        ut.append(.write(c))
        if queue.isEmpty, case .stopping = phase { finishStop(now: now) }
        return ut
    }

    /// En hel ram från någon av Whoops karakteristiker.
    public mutating func receive(_ f: FrameAssembly.Frame, now: Date) -> [Action] {
        if f.crc32OK, let r = CommandResponse(inner: f.inner) { return response(r) }
        guard f.inner.first == RealtimePulse.packetType, phase == .on else { return [] }
        guard f.crc32OK else {
            progress.corruptFrames += 1
            return once("puls-ram trasig")
        }
        progress.frames += 1
        var ut: [Action] = once("puls-ram", label: "puls-ram \(f.inner.count)")
        guard let m = RealtimePulse.measurement(inner: f.inner) else { return ut + once("puls-orimlig") }
        progress.pulses += 1
        progress.lastPulseAt = now
        startsWithoutPulse = 0
        gaveUpMarked = false
        ut += once("puls-första")
        ut.append(.pulse(m))
        return ut
    }

    /// Den senaste skrivningen gick inte fram. Ett start görs om vid nästa
    /// `resendAfter` (räknas som ett start); ett stopp görs om, högst
    /// `maxStopAttempts` gånger.
    public mutating func writeFailed(now: Date) -> [Action] {
        guard lastStep == .off else { return [.mark("puls-skrivfel på")] }
        let ut: [Action] = [.mark("puls-skrivfel av")]
        let reason: StopReason
        switch phase {
        case .stopping(let r): reason = r
        case .off: reason = .done
        case .on: return ut
        }
        guard stopAttempts < config.maxStopAttempts else {
            queue = []
            finishStop(now: now)
            return ut
        }
        phase = .stopping(reason)
        queue = [.off]
        nextWriteAt = now.addingTimeInterval(config.retryDelay)
        return ut
    }

    /// Appen avslutas: stoppet på en gång, utan mellanrum. Bara om passet vill ha puls.
    public mutating func flushStop(now: Date) -> [Action] {
        guard isArmed else { return [] }
        var ut: [Action] = []
        if case .stopping = phase {} else { ut += stop(now: now, reason: .terminate) }
        for step in queue {
            let c = command(for: step)
            awaiting.append((c, now))
            lastStep = step
            ut.append(.mark(writeMark(c)))
            ut.append(.write(c))
        }
        queue = []
        finishStop(now: now)
        return ut
    }

    // MARK: Inuti

    private mutating func finishStop(now: Date) {
        phase = .off
        progress.stoppedAt = now
    }

    private mutating func command(for step: Step) -> WhoopCommand {
        let s = nextSequence
        nextSequence = nextSequence &+ 1
        return .realtimeHeartRate(on: step == .on, sequence: s)
    }

    private mutating func response(_ r: CommandResponse) -> [Action] {
        guard let i = awaiting.firstIndex(where: {
            $0.command.number.rawValue == r.command && $0.command.sequence == r.sequence
        }) else { return [] }
        let c = awaiting[i].command
        // Mätt på 145: först 2, sedan 1. Vänta på nästa svar efter en 2:a.
        guard r.result != 2 else { return [] }
        awaiting.remove(at: i)
        guard c.payload == [0x01] else { return [] }
        progress.startResults.append(r.result)
        // Bandet sade nej: inga fler försök (passet kan ändå få 2A37).
        if r.result != 1 {
            startsWithoutPulse = config.maxStartsWithoutPulse
            refused = true
        }
        return [.mark("puls-svar \(r.result)")]
    }

    /// BESLUT B116. Ett start som bandet inte svarat på i tid lämnar märket `puls-svar saknas`.
    private mutating func expireResponses(now: Date) -> [Action] {
        var ut: [Action] = []
        while let first = awaiting.first, now.timeIntervalSince(first.sentAt) > config.commandTimeout {
            awaiting.removeFirst()
            if first.command.payload == [0x01] {
                progress.startResults.append(nil)
                ut.append(.mark("puls-svar saknas"))
            }
        }
        return ut
    }

    // MARK: Märkena (BESLUT B116, METOD M67)

    /// `puls-skrev på 201`: vilket kommando som lämnades till skrivningen, och dess sekvens.
    private func writeMark(_ c: WhoopCommand) -> String {
        "puls-skrev " + (c.payload == [0x01] ? "på" : "av") + " \(c.sequence)"
    }

    /// `puls-slut r<ramar> p<pulser> t<trasiga>`: bara antal.
    private var summaryMark: String {
        "puls-slut r\(progress.frames) p\(progress.pulses) t\(progress.corruptFrames)"
    }

    /// Ett märke högst en gång per pass.
    private mutating func once(_ key: String, label: String? = nil) -> [Action] {
        marked.insert(key).inserted ? [.mark(label ?? key)] : []
    }
}
