import Foundation
import HeartRate
import WhoopFrames

/// METOD M90 · BESLUT B200
/// Nuläget: en kort mätning i vila när som helst på dagen, utan pass. De första sekunderna är till för att pulsen ska
/// lägga sig och räknas inte; sedan mäts pulsen och RMSSD ur bandets livepuls, med samma rensning som natten. Historiken
/// (K18) säger efteråt om armen var stilla, och fyller talen om livepulsen inte kom fram (BESLUT B201).
public struct SpotCheck: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// När Mät trycktes.
    public var start: Date
    /// Bandets historik har nått förbi mätningens slut, eller slutat väntas på. Ett tal som då saknas kommer inte.
    public var isDone: Bool
    /// Medianen av bandets puls, slag/min.
    public var pulse: Double?
    /// Millisekunder.
    public var rmssd: Double?
    /// Armen rörde sig: mätningen räknas inte in i det vanliga.
    public var moved: Bool

    public init(id: UUID = UUID(), start: Date, isDone: Bool = false, pulse: Double? = nil, rmssd: Double? = nil,
                moved: Bool = false) {
        self.id = id
        self.start = start
        self.isDone = isDone
        self.pulse = pulse
        self.rmssd = rmssd
        self.moved = moved
    }

    // MARK: Gränserna — METOD M90

    /// METOD M90. Så länge får pulsen lägga sig innan mätningen räknas, sekunder.
    public static let settleSeconds = 30
    /// METOD M90. Så lång är mätningen, sekunder.
    public static let measureSeconds = 120
    public static let totalSeconds = settleSeconds + measureSeconds
    /// METOD M90. RMSSD kräver så många skillnader mellan slag.
    public static let minDifferences = 60
    /// METOD M90. Pulsen kräver så många sekunder.
    public static let minPulseSeconds = 60
    /// METOD M90. Medelrörelsen (|Δg|) från vilken armen inte var stilla (som M25).
    public static let stillLimit = 0.02
    /// METOD M90. Så länge väntar en mätning på bandets historik.
    public static let waitSeconds: TimeInterval = 2 * 86_400
    /// METOD M90. Det vanliga räknas ur mätningarna så många dagar före.
    public static let historyDays = 28
    /// METOD M90. Golv för spridningen: puls i slag/min och ln RMSSD (som M89).
    static let pulseSDFloor = 1.0
    static let lnSDFloor = 0.05

    /// När mätningen är klar och armen får röra sig.
    public var end: Date { start.addingTimeInterval(TimeInterval(Self.totalSeconds)) }

    // MARK: Talen

    /// Mätningen fylld ur bandets poster. Oförändrad medan historiken inte nått förbi slutet; efter `waitSeconds` är den
    /// klar utan tal.
    public func filled(from series: K18Series, now: Date) -> SpotCheck {
        guard !isDone else { return self }
        var ut = self
        let från: Int = Int(start.timeIntervalSince1970.rounded(.up)) + Self.settleSeconds
        let till: Int = från + Self.measureSeconds
        guard let sista = series.records.last, sista.time >= till else {
            ut.isDone = now.timeIntervalSince(end) > Self.waitSeconds
            return ut
        }
        ut.isDone = true
        let inne: [HeartRateSample] = series.records.filter { (r: K18Record) -> Bool in r.time >= från && r.time < till }
            .map(K18Beats.sample)
        ut.take(Self.numbers(inne, minPulse: Self.minPulseSeconds, minDifferences: Self.minDifferences))
        let rörelse: [Double] = series.movementPerSecond
            .filter { (m: K18Series.Movement) -> Bool in m.time >= från && m.time < till }
            .map { (m: K18Series.Movement) -> Double in m.value }
        if let m = Statistics.mean(rörelse) { ut.moved = m >= Self.stillLimit }
        return ut
    }

    /// Puls och RMSSD ur en rad sekunder.
    public struct Numbers: Equatable, Sendable {
        public var pulse: Double?
        public var rmssd: Double?
    }

    private mutating func take(_ n: Numbers) {
        if let p = n.pulse { pulse = p }
        if let r = n.rmssd { rmssd = r }
    }

    static func numbers(_ samples: [HeartRateSample], minPulse: Int, minDifferences: Int) -> Numbers {
        var ut = Numbers()
        let puls: [Double] = samples.filter { (s: HeartRateSample) -> Bool in s.bpm > 0 }
            .map { (s: HeartRateSample) -> Double in Double(s.bpm) }
        if puls.count >= minPulse { ut.pulse = Statistics.median(puls) }
        let slag: [Beat] = RRCleaning.clean(K18Beats.recording(samples: samples))
        let kvadrater: [Double] = RRCleaning.differences(slag).map { (d: RRCleaning.Difference) -> Double in
            d.milliseconds * d.milliseconds
        }
        if kvadrater.count >= minDifferences, let m = Statistics.mean(kvadrater), m > 0 { ut.rmssd = m.squareRoot() }
        return ut
    }

    /// METOD M90 · BESLUT B201. Mätningen med talen ur livepulsen, direkt när den är slut. Inte klar förrän historiken
    /// sagt om armen var stilla (`filled`). Oförändrad när livepulsen inte räckte.
    public func measured(live: [HeartRateSample]) -> SpotCheck {
        var ut = self
        let från: Date = start.addingTimeInterval(TimeInterval(Self.settleSeconds))
        ut.take(Self.numbers(live.filter { (s: HeartRateSample) -> Bool in s.time >= från && s.time < end },
                             minPulse: Self.minPulseSeconds, minDifferences: Self.minDifferences))
        return ut
    }

    // MARK: Live

    /// METOD M90. HRV live räknas över så här många av de senaste sekunderna, ur minst så här många skillnader.
    public static let liveSeconds = 60
    public static let liveMinDifferences = 30

    /// RMSSD över den senaste minuten av livepulsen; `nil` tills slagen räcker.
    public static func liveRMSSD(_ live: [HeartRateSample]) -> Double? {
        guard let sista = live.last?.time else { return nil }
        let från: Date = sista.addingTimeInterval(-TimeInterval(liveSeconds))
        return numbers(live.filter { (s: HeartRateSample) -> Bool in s.time > från }, minPulse: 1,
                       minDifferences: liveMinDifferences).rmssd
    }

    // MARK: Det vanliga

    /// Dina vanliga värden vid en mätning: området för pulsen och för RMSSD (ms).
    public struct Usual: Equatable, Sendable {
        public var pulse: ClosedRange<Double>?
        public var rmssd: ClosedRange<Double>?
    }

    /// Mätningarna som `check` jämförs mot: klara, stilla, och upp till `historyDays` dagar före den.
    static func earlier(than check: SpotCheck, in all: [SpotCheck]) -> [SpotCheck] {
        let från: Date = check.start.addingTimeInterval(-Double(historyDays) * 86_400)
        return all.filter { (c: SpotCheck) -> Bool in
            c.id != check.id && c.isDone && !c.moved && c.start < check.start && c.start >= från
        }
    }

    /// METOD M90. Medel ± en SD av de tidigare mätningarna (RMSSD i ln), bredare när de är få (M7:s faktor). `nil` med
    /// färre än `Baseline.minNightsForRange`.
    public static func usual(for check: SpotCheck, in all: [SpotCheck]) -> Usual {
        let före: [SpotCheck] = earlier(than: check, in: all)
        let ln: [Double] = före.compactMap { (c: SpotCheck) -> Double? in
            c.rmssd.flatMap { (r: Double) -> Double? in r > 0 ? log(r) : nil }
        }
        let område: ClosedRange<Double>? = range(ln, floor: lnSDFloor)
        return Usual(pulse: range(före.compactMap(\.pulse), floor: pulseSDFloor),
                     rmssd: område.map { (o: ClosedRange<Double>) -> ClosedRange<Double> in
                         exp(o.lowerBound)...exp(o.upperBound)
                     })
    }

    static func range(_ v: [Double], floor: Double) -> ClosedRange<Double>? {
        guard v.count >= Baseline.minNightsForRange, let m = Statistics.mean(v),
              let sd = Statistics.sampleStandardDeviation(v) else { return nil }
        let bredd: Double = max(sd, floor) * Baseline.widthFactor(nights: v.count)
        return (m - bredd)...(m + bredd)
    }
}
