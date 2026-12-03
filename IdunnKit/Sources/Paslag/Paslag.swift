import Foundation

/// BESLUT B172 · METOD M89
/// Påslaget: dygnets kurva 0–3, minut för minut. Natten räknar fönstrets puls och ln RMSSD mot de egna nätternas
/// fönster 1–28 dagar före i samma stadium, över hela natten (robust: median och MAD, BESLUT B187). Dagen räknar
/// pulsen mot den puls rörelsen förklarar: en tabell över de egna 28 dagarna före (vakna minuter utanför pass), med
/// decilfack för rörelsen nu och för rörelsen före (glidande medel, BESLUT B169), spridningen per fack och en
/// förskjutning ur de senaste dagarna (BESLUT B170). Nattens fönster jämnas inte (BESLUT B187). Skalan klipps till
/// 0–3; lugnt under 1, påslag 1–2, högt från 2.
/// `tools/paslag.py` räknar samma sak i Python och är facit: `PaslagTests` kräver samma tal ur samma påhittade dygn.
/// Bara Foundation. Dygnen är värden: dagnummer är dagar sedan 1970-01-01 i lokal tid, minuter är Unix-minuter.
public enum Paslag {
    /// M25: en stilla minut rör sig mindre än så.
    public static let still = 0.02
    /// MAD → SD för normalfördelning (standard).
    public static let madSD = 1.4826

    /// Stadierna som heltal (samma som epokerna i natten).
    public enum Stage {
        public static let awake = 0
        public static let light = 1
        public static let deep = 2
        public static let rem = 3
    }

    // MARK: Reglerna

    /// METOD M89. Startpunkten (BESLUT B168) med dagens variant ur B169 (rörelsen före som glidande medel,
    /// spridningen per fack) och förskjutningen ur B170.
    public struct Rules: Equatable, Sendable {
        /// Historikens längd, dagar före (M57:s fönster).
        public var days: Int
        /// Decilfack för rörelsen nu och för rörelsen före.
        public var bins: Int
        /// Minuterna före (bara när `beforeTau` är 0).
        public var before: Int
        /// Medel av minuterna före kräver så många minuter med rörelse (bara när `beforeTau` är 0).
        public var beforeMin: Int
        /// Ett fack (nu × före) kräver så många minuter, annars gäller bara facket för nu.
        public var cellMin: Int
        /// Dagmodellen kräver så många minuter i historiken (cirka två vakna dygn).
        public var historyMin: Int
        /// Robust SD för dagens avvikelse, slag/min, minst så här.
        public var sdFloorDay: Double
        /// BESLUT B169. 0: medel av minuterna före; annars rörelsen före som glidande medel med den här
        /// tidskonstanten i minuter (pulsens tröghet).
        public var beforeTau: Double
        /// BESLUT B169: spridningen per fack för rörelsen nu i stället för en för hela historiken.
        public var sdPerBin: Bool
        /// BESLUT B170. Rörelsens förskjutning ur så här många senaste dagar; 0 slår av.
        public var recentDays: Int
        /// M4: 5 minuter.
        public var windowS: Int
        /// M4: ett fönster kräver så många skillnader (och slag).
        public var minDiffs: Int
        /// Ett fönster som är mer vaket än så räknas inte på natten.
        public var maxAwake: Double
        /// Ett stadium kräver så många fönster i historiken, annars gäller alla stadier.
        public var nightMin: Int
        /// BESLUT B187. false jämför med samma stadium över hela natten; true med samma stadium och halva av natten
        /// (B166–B171), så att pulsens nedgång över natten räknas bort.
        public var nightByHalf: Bool
        /// Robust SD för fönstrets puls, slag/min, minst så här.
        public var sdFloorPulse: Double
        /// Robust SD för fönstrets ln RMSSD, minst så här.
        public var sdFloorLnR: Double
        /// Nattens z = vikt · z_puls + (1 − vikt) · (−z_lnRMSSD).
        public var nightPulseWeight: Double
        /// BESLUT B183. Vilan som nollpunkt: dagens värde = zeroDay + scale · z, nattens = zeroNight + scale · z, klippt
        /// 0–cap. 0, 0, 1 ger B166:s skala.
        public var zeroDay: Double
        public var zeroNight: Double
        public var scale: Double
        /// BESLUT B183. Glidande median över så många minuter (centrerad); 0 slår av.
        public var smoothing: Int
        /// BESLUT B187. false låter nattens fönster stå ojämnade (de är redan medel över 5 minuter); true jämnar dem
        /// som resten (B183), så att en ensam topp försvinner.
        public var smoothNight: Bool
        /// Skalans tak.
        public var cap: Double
        /// Påslag från så här.
        public var elevated: Double
        /// Högt påslag från så här.
        public var high: Double

        public init(days: Int = 28, bins: Int = 10, before: Int = 10, beforeMin: Int = 5, cellMin: Int = 30,
                    historyMin: Int = 2000, sdFloorDay: Double = 1.0, beforeTau: Double = 3.0,
                    sdPerBin: Bool = true, recentDays: Int = 3, windowS: Int = 300, minDiffs: Int = 120,
                    maxAwake: Double = 0.5, nightMin: Int = 10, nightByHalf: Bool = false, sdFloorPulse: Double = 1.0,
                    sdFloorLnR: Double = 0.05, nightPulseWeight: Double = 0.5, zeroDay: Double = 1.1,
                    zeroNight: Double = 0.5, scale: Double = 0.5, smoothing: Int = 15, smoothNight: Bool = false,
                    cap: Double = 3.0, elevated: Double = 1.0, high: Double = 2.0) {
            self.days = days
            self.bins = bins
            self.before = before
            self.beforeMin = beforeMin
            self.cellMin = cellMin
            self.historyMin = historyMin
            self.sdFloorDay = sdFloorDay
            self.beforeTau = beforeTau
            self.sdPerBin = sdPerBin
            self.recentDays = recentDays
            self.windowS = windowS
            self.minDiffs = minDiffs
            self.maxAwake = maxAwake
            self.nightMin = nightMin
            self.nightByHalf = nightByHalf
            self.sdFloorPulse = sdFloorPulse
            self.sdFloorLnR = sdFloorLnR
            self.nightPulseWeight = nightPulseWeight
            self.zeroDay = zeroDay
            self.zeroNight = zeroNight
            self.scale = scale
            self.smoothing = smoothing
            self.smoothNight = smoothNight
            self.cap = cap
            self.elevated = elevated
            self.high = high
        }
    }

    // MARK: Indata

    /// En minut ur dygnet: Unix-minut, medelpuls och rörelse (M24: medel av |Δg|).
    public struct Minute: Equatable, Sendable {
        public var minute: Int
        public var pulse: Double?
        public var movement: Double?

        public init(minute: Int, pulse: Double?, movement: Double?) {
            self.minute = minute
            self.pulse = pulse
            self.movement = movement
        }
    }

    /// Ett 5-minutersfönster på natten.
    public struct Window: Equatable, Sendable {
        /// Unix-sekunder.
        public var start: Int
        public var pulse: Double?
        public var lnR: Double?
        public var stage: Int?
        /// Andelen av fönstret som är vaket.
        public var awake: Double
        /// 0 första halvan av natten, 1 andra.
        public var half: Int

        public init(start: Int, pulse: Double?, lnR: Double?, stage: Int?, awake: Double, half: Int) {
            self.start = start
            self.pulse = pulse
            self.lnR = lnR
            self.stage = stage
            self.awake = awake
            self.half = half
        }
    }

    /// En natt: uppvakningsdagen som dagnummer (dagar sedan 1970-01-01 i lokal tid), sömnperiodens början och slut
    /// i Unix-sekunder och fönstren.
    public struct Night: Equatable, Sendable {
        public var day: Int
        public var on: Int
        public var off: Int
        public var windows: [Window]

        public init(day: Int, on: Int, off: Int, windows: [Window]) {
            self.day = day
            self.on = on
            self.off = off
            self.windows = windows
        }
    }

    /// Ett pass i Unix-minuter, sista minuten med.
    public struct Session: Equatable, Sendable {
        public var start: Int
        public var end: Int

        public init(start: Int, end: Int) {
            self.start = start
            self.end = end
        }
    }

    /// (rörelse nu, rörelse före, puls) för en vaken minut utanför pass.
    public typealias Point = (now: Double, before: Double, pulse: Double)

    // MARK: Hjälpare

    /// Heltalsdivision som rundar mot minus oändligheten (Pythons `//`).
    static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    /// Lokal dag (dagar sedan 1970-01-01) för Unix-sekunden `t`; `utcOffset` ger sekunder öster om Greenwich.
    static func localDay(_ t: Int, _ utcOffset: (Int) -> Int) -> Int {
        floorDiv(t + utcOffset(t), 86400)
    }

    /// `statistics.median`: medel av de två mittersta vid jämnt antal.
    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        let n = s.count
        if n == 0 { return .nan }
        if n % 2 == 1 { return s[n / 2] }
        return (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// Median och MAD · 1,4826.
    public static func robust(_ v: [Double]) -> (median: Double, sd: Double) {
        let m = median(v)
        return (m, madSD * median(v.map { abs($0 - m) }))
    }

    /// Klipper till 0 … tak.
    public static func clip(_ z: Double, rules: Rules = Rules()) -> Double {
        min(rules.cap, max(0.0, z))
    }

    /// `bisect.bisect_left`: antal element < x i sorterad a.
    static func lowerBound(_ a: [Double], _ x: Double) -> Int {
        var lo = 0, hi = a.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if a[mid] < x { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// `bisect.bisect_right`: antal element ≤ x i sorterad a.
    static func upperBound(_ a: [Double], _ x: Double) -> Int {
        var lo = 0, hi = a.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if a[mid] <= x { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    // MARK: Natten

    /// Fönster om `rules.windowS` sekunder från insomningen: pulsen ur de behållna slagen (60000 / medel RR), ln RMSSD
    /// ur skillnaderna (M4), stadiet med flest sekunder och andelen vaken. `beats` är (tid, RR ms), `diffs` (tid, ms).
    /// `epochs` är stadiet per epok av `epochS` sekunder från `on` (negativt: saknas).
    public static func windows(diffs: [(time: Double, ms: Double)], beats: [(time: Double, rr: Double)],
                               on: Int, off: Int, epochs: [Int]?, epochS: Int,
                               rules: Rules = Rules()) -> [Window] {
        var out: [Window] = []
        let mid = Double(on + off) / 2
        let sb = beats.sorted { ($0.time, $0.rr) < ($1.time, $1.rr) }
        let sbT = sb.map { $0.time }
        let sd = diffs.sorted { ($0.time, $0.ms) < ($1.time, $1.ms) }
        let sdT = sd.map { $0.time }
        var k = 0
        while on + (k + 1) * rules.windowS <= off {
            let a = on + k * rules.windowS
            let b = on + (k + 1) * rules.windowS
            k += 1
            let i = lowerBound(sbT, Double(a)), j = lowerBound(sbT, Double(b))
            var rrSum = 0.0
            for x in sb[i..<j] { rrSum += x.rr }
            let rrCount = j - i
            let i2 = lowerBound(sdT, Double(a)), j2 = lowerBound(sdT, Double(b))
            let dCount = j2 - i2
            var pulse: Double?
            if rrCount >= rules.minDiffs {
                pulse = 60000.0 / (rrSum / Double(rrCount))
            }
            var lnR: Double?
            if dCount >= rules.minDiffs {
                var sq = 0.0
                for x in sd[i2..<j2] { sq += x.ms * x.ms }
                let rm = (sq / Double(dCount)).squareRoot()
                if rm > 0 { lnR = log(rm) }
            }
            var stage: Int?
            var awake = 0.0
            if let epochs = epochs {
                var sek = [0.0, 0.0, 0.0, 0.0]
                var e = max(0, (a - on) / epochS)
                while e < epochs.count && on + e * epochS < b {
                    let s = epochs[e]
                    if s >= 0 && s < 4 {
                        sek[s] += Double(max(0, min(b, on + (e + 1) * epochS) - max(a, on + e * epochS)))
                    }
                    e += 1
                }
                awake = sek[Stage.awake] / Double(rules.windowS)
                for s in [Stage.light, Stage.deep, Stage.rem, Stage.awake] {
                    if sek[s] > 0 && (stage == nil || sek[s] > sek[stage!]) { stage = s }
                }
            }
            let half = Double(a + b) / 2 < mid ? 0 : 1
            out.append(Window(start: a, pulse: pulse, lnR: lnR, stage: stage, awake: awake, half: half))
        }
        return out
    }

    private struct GroupKey: Hashable {
        var stage: Int?
        var half: Int?
    }

    private struct Base {
        var pulseMedian: Double
        var pulseSD: Double
        var lnRMedian: Double
        var lnRSD: Double
    }

    /// Per natt (index i listan): fönstrets start → påslag. Ett fönster räknas när det inte är mest vaket och
    /// historiken (nätter med uppvakningsdag 1–`days` dagar före) har nog fönster i samma stadium, annars i alla
    /// stadier. BESLUT B187: över hela natten; med `nightByHalf` (B166–B171) i samma halva. En natt utan något fönster
    /// i historiken saknas i svaret.
    public static func nightValues(_ nights: [Night], rules: Rules = Rules()) -> [Int: [Int: Double]] {
        var out: [Int: [Int: Double]] = [:]
        for (idx, n) in nights.enumerated() {
            var history: [Window] = []
            for m in nights where n.day - rules.days <= m.day && m.day <= n.day - 1 {
                for w in m.windows where w.pulse != nil && w.lnR != nil && w.awake <= rules.maxAwake {
                    history.append(w)
                }
            }
            if history.isEmpty { continue }
            var cache: [GroupKey: Base?] = [:]

            func base(_ stage: Int?, _ half: Int?) -> Base? {
                let key = GroupKey(stage: stage, half: half)
                if let c = cache[key] { return c }
                var pulses: [Double] = []
                var lnRs: [Double] = []
                for w in history where (half == nil || w.half == half) && (stage == nil || w.stage == stage) {
                    pulses.append(w.pulse!)
                    lnRs.append(w.lnR!)
                }
                var result: Base?
                if pulses.count >= rules.nightMin {
                    let p = robust(pulses)
                    let l = robust(lnRs)
                    result = Base(pulseMedian: p.median, pulseSD: max(p.sd, rules.sdFloorPulse),
                                  lnRMedian: l.median, lnRSD: max(l.sd, rules.sdFloorLnR))
                }
                cache[key] = .some(result)
                return result
            }

            var values: [Int: Double] = [:]
            for w in n.windows {
                guard let pulse = w.pulse, let lnR = w.lnR, w.awake <= rules.maxAwake else { continue }
                let half: Int? = rules.nightByHalf ? w.half : nil
                guard let b = base(w.stage, half) ?? base(nil, half) else { continue }
                let zp = (pulse - b.pulseMedian) / b.pulseSD
                let zl = -(lnR - b.lnRMedian) / b.lnRSD
                values[w.start] = clip(rules.zeroNight + rules.scale * (rules.nightPulseWeight * zp + (1 - rules.nightPulseWeight) * zl),
                                       rules: rules)
            }
            out[idx] = values
        }
        return out
    }

    // MARK: Dagen

    fileprivate struct Cell: Hashable {
        var i: Int
        var j: Int
    }

    /// Tabellen ur historiken: (rörelse nu, medel före, puls) → median puls per fack, och avvikelsens robusta SD.
    public struct DayModel: Equatable, Sendable {
        fileprivate var edgesNow: [Double]
        fileprivate var edgesBefore: [Double]
        fileprivate var cell: [Cell: Double]
        fileprivate var row: [Int: Double]
        fileprivate var sd: Double
        fileprivate var sdRow: [Int: Double]

        /// Facket för rörelsen nu (`bisect_right`).
        public func bin(now: Double) -> Int {
            Paslag.upperBound(edgesNow, now)
        }

        /// Den puls rörelsen förklarar: cellens median, annars radens, annars medianen av alla raders medianer.
        public func expected(now: Double, before: Double) -> Double {
            let i = Paslag.upperBound(edgesNow, now)
            let j = Paslag.upperBound(edgesBefore, before)
            if let c = cell[Cell(i: i, j: j)] { return c }
            if let r = row[i] { return r }
            return Paslag.median(Array(row.values))
        }

        /// Avvikelsens robusta SD i facket för rörelsen nu, annars den gemensamma.
        public func spread(now: Double) -> Double {
            sdRow[Paslag.upperBound(edgesNow, now)] ?? sd
        }
    }

    /// Fackens kanter: `s[int(n · k / fack)]` för k = 1 … fack − 1 ur den sorterade v.
    static func edges(_ v: [Double], _ bins: Int) -> [Double] {
        let s = v.sorted()
        let n = s.count
        var out: [Double] = []
        for k in stride(from: 1, to: bins, by: 1) {
            out.append(s[(n * k) / bins])
        }
        return out
    }

    /// Anpassar dagmodellen ur historikens punkter; `nil` när historiken är för kort.
    public static func fit(_ points: [Point], rules: Rules = Rules()) -> DayModel? {
        if points.count < rules.historyMin || points.isEmpty { return nil }
        let kn = edges(points.map { $0.now }, rules.bins)
        let kf = edges(points.map { $0.before }, rules.bins)
        var cells: [Cell: [Double]] = [:]
        var rows: [Int: [Double]] = [:]
        for p in points {
            let i = upperBound(kn, p.now), j = upperBound(kf, p.before)
            cells[Cell(i: i, j: j), default: []].append(p.pulse)
            rows[i, default: []].append(p.pulse)
        }
        var cell: [Cell: Double] = [:]
        for (k, v) in cells where v.count >= rules.cellMin { cell[k] = median(v) }
        var row: [Int: Double] = [:]
        for (k, v) in rows { row[k] = median(v) }
        var model = DayModel(edgesNow: kn, edgesBefore: kf, cell: cell, row: row, sd: 1.0, sdRow: [:])
        let res = points.map { $0.pulse - model.expected(now: $0.now, before: $0.before) }
        model.sd = max(robust(res).sd, rules.sdFloorDay)
        if rules.sdPerBin {
            var perRow: [Int: [Double]] = [:]
            for (p, e) in zip(points, res) {
                perRow[upperBound(kn, p.now), default: []].append(e)
            }
            for (k, v) in perRow where v.count >= rules.cellMin {
                model.sdRow[k] = max(robust(v).sd, rules.sdFloorDay)
            }
        }
        return model
    }

    /// BESLUT B169. Rörelsen före varje minut som ett exponentiellt glidande medel (tidskonstant `tau` minuter), utan
    /// minuten själv. Minuter utan rörelse hoppas över helt; efter ett glapp på mer än `gap` minuter börjar medlet om.
    public static func smoothedBefore(_ minutes: [Minute], tau: Double, gap: Int = 10) -> [Int: Double] {
        var out: [Int: Double] = [:]
        var e: Double?
        var prev = 0
        for m in minutes {
            guard let mv = m.movement else { continue }
            if let cur = e, m.minute - prev <= gap {
                out[m.minute] = cur
                let a = exp(-Double(m.minute - prev) / tau)
                e = a * cur + (1 - a) * mv
            } else {
                e = mv
            }
            prev = m.minute
        }
        return out
    }

    /// BESLUT B170. Per fack för rörelsen nu: medianen av avvikelsen från tabellen de senaste dagarna minus samma
    /// median i det stillaste facket. Ett fack med färre än `cellMin` minuter får ingen förskjutning.
    public static func shift(_ model: DayModel, recent: [Point], rules: Rules = Rules()) -> [Int: Double] {
        if rules.recentDays <= 0 || recent.isEmpty { return [:] }
        var res: [Int: [Double]] = [:]
        for p in recent {
            res[upperBound(model.edgesNow, p.now), default: []]
                .append(p.pulse - model.expected(now: p.now, before: p.before))
        }
        var med: [Int: Double] = [:]
        for (k, v) in res where v.count >= rules.cellMin { med[k] = median(v) }
        guard let lowest = med.keys.min(), let b0 = med[lowest] else { return [:] }
        return med.mapValues { $0 - b0 }
    }

    /// Medel av rörelsen de `rules.before` minuterna före, när minst `beforeMin` har rörelse (bara när `beforeTau` är 0).
    private static func meanBefore(_ per: [Int: Minute], _ m: Int, _ rules: Rules) -> Double? {
        var sum = 0.0
        var n = 0
        for x in stride(from: m - rules.before, to: m, by: 1) {
            if let mv = per[x]?.movement {
                sum += mv
                n += 1
            }
        }
        return n >= rules.beforeMin ? sum / Double(n) : nil
    }

    // MARK: Hela dygnet

    /// Kurvan: påslaget 0–3 per Unix-minut, minuterna inom en sömnperiod och i pass, och lokal dag per minut ur
    /// `minutes`.
    public struct Curve: Equatable, Sendable {
        public var values: [Int: Double]
        public var night: Set<Int>
        public var inSession: Set<Int>
        public var dayOf: [Int: Int]

        public init(values: [Int: Double], night: Set<Int>, inSession: Set<Int>, dayOf: [Int: Int]) {
            self.values = values
            self.night = night
            self.inSession = inSession
            self.dayOf = dayOf
        }
    }

    /// Påslaget för varje minut i `days` (lokala dagnummer; `nil` är alla). Natten först, sedan dagen per lokal dag:
    /// tabellen ur dagarna före (minuter i natt och pass är inte med), förskjutningen ur de senaste dagarna.
    /// Passens minuter får också ett värde (kurvan går genom dem). `utcOffset` ger sekunder öster om Greenwich.
    public static func curve(minutes: [Minute], nights: [Night], sessions: [Session],
                             utcOffset: (Int) -> Int, rules: Rules = Rules(), days: Set<Int>? = nil) -> Curve {
        var per: [Int: Minute] = [:]
        var dayOf: [Int: Int] = [:]
        for m in minutes {
            per[m.minute] = m
            dayOf[m.minute] = localDay(m.minute * 60, utcOffset)
        }
        var inSession = Set<Int>()
        for s in sessions where s.end >= s.start {
            for m in s.start...s.end { inSession.insert(m) }
        }
        var night = Set<Int>()
        for n in nights {
            let last = floorDiv(n.off - 1, 60)
            var m = floorDiv(n.on, 60)
            while m <= last {
                night.insert(m)
                m += 1
            }
        }
        var values: [Int: Double] = [:]
        // natten
        let nv = nightValues(nights, rules: rules)
        for idx in nv.keys.sorted() {
            guard let v = nv[idx] else { continue }
            for start in v.keys.sorted() {
                guard let p = v[start] else { continue }
                var m = floorDiv(start, 60)
                let end = floorDiv(start + rules.windowS, 60)
                while m < end {
                    if days == nil || days!.contains(localDay(m * 60, utcOffset)) { values[m] = p }
                    m += 1
                }
            }
        }
        let windowMinutes: Set<Int> = rules.smoothNight ? [] : Set(values.keys)   // BESLUT B187: jämnas inte
        // dagen: en tabell per lokal dag ur dagarna före
        var fore: [Int: Double] = [:]
        if rules.beforeTau > 0 {
            fore = smoothedBefore(minutes, tau: rules.beforeTau)
        } else {
            for m in minutes {
                if let f = meanBefore(per, m.minute, rules) { fore[m.minute] = f }
            }
        }
        var pointsPerDay: [Int: [Point]] = [:]
        var minutesPerDay: [Int: [Minute]] = [:]
        for m in minutes {
            guard let day = dayOf[m.minute] else { continue }
            minutesPerDay[day, default: []].append(m)
            guard let pulse = m.pulse, let mv = m.movement, let f = fore[m.minute],
                  !night.contains(m.minute), !inSession.contains(m.minute) else { continue }
            pointsPerDay[day, default: []].append((now: mv, before: f, pulse: pulse))
        }
        for day in minutesPerDay.keys.sorted() {
            if let days = days, !days.contains(day) { continue }
            var hist: [Point] = []
            for x in stride(from: day - rules.days, to: day, by: 1) { hist.append(contentsOf: pointsPerDay[x] ?? []) }
            guard let model = fit(hist, rules: rules) else { continue }
            var recent: [Point] = []
            for x in stride(from: day - rules.recentDays, to: day, by: 1) {
                recent.append(contentsOf: pointsPerDay[x] ?? [])
            }
            let skift = shift(model, recent: recent, rules: rules)
            for m in minutesPerDay[day] ?? [] {
                guard values[m.minute] == nil, let pulse = m.pulse, let mv = m.movement else { continue }
                let f = fore[m.minute] ?? mv
                let o = mv >= still ? (skift[model.bin(now: mv)] ?? 0.0) : 0.0
                values[m.minute] = clip(rules.zeroDay + rules.scale * (pulse - model.expected(now: mv, before: f) - o)
                                            / model.spread(now: mv), rules: rules)
            }
        }
        return Curve(values: smooth(values, window: rules.smoothing, keep: windowMinutes), night: night,
                     inSession: inSession, dayOf: dayOf)
    }

    /// BESLUT B183. Glidande median över `window` minuter, centrerad, av minuterna som har ett värde; minuter utan värde
    /// får inget. 0 eller 1: oförändrat. BESLUT B187: minuterna i `keep` (nattens fönster) behåller sitt värde, men
    /// räknas med i medianen för grannarna. Som `utjamna` i `tools/paslag.py`.
    public static func smooth(_ values: [Int: Double], window: Int, keep: Set<Int> = []) -> [Int: Double] {
        guard window > 1, !values.isEmpty else { return values }
        let h: Int = window / 2
        var out: [Int: Double] = [:]
        out.reserveCapacity(values.count)
        for (m, value) in values {
            if keep.contains(m) {
                out[m] = value
                continue
            }
            var v: [Double] = []
            for x in (m - h)...(m + h) {
                if let y = values[x] { v.append(y) }
            }
            out[m] = median(v)
        }
        return out
    }

    // MARK: Dygnets tal och skalan

    /// Kortets tal för ett dygn: minuter i högt påslag vaken utanför pass och i pass, och andelen av nattens sömn
    /// (natten med uppvakning den dagen) i högt.
    public struct DayNumbers: Equatable, Sendable {
        public var highOutsideSessions: Int
        public var highInSessions: Int
        public var sleepHigh: Double?

        public init(highOutsideSessions: Int, highInSessions: Int, sleepHigh: Double?) {
            self.highOutsideSessions = highOutsideSessions
            self.highInSessions = highInSessions
            self.sleepHigh = sleepHigh
        }
    }

    public static func dayNumbers(nights: [Night], curve: Curve, day: Int, rules: Rules = Rules()) -> DayNumbers {
        var outside = 0, inside = 0
        for (m, v) in curve.values {
            if curve.dayOf[m] != day || curve.night.contains(m) || v < rules.high { continue }
            if curve.inSession.contains(m) { inside += 1 } else { outside += 1 }
        }
        var sleep: Double?
        for n in nights where n.day == day {
            var count = 0, high = 0
            var m = floorDiv(n.on, 60)
            let last = floorDiv(n.off - 1, 60)
            while m <= last {
                if let v = curve.values[m] {
                    count += 1
                    if v >= rules.high { high += 1 }
                }
                m += 1
            }
            if count > 0 { sleep = Double(high) / Double(count) }
        }
        return DayNumbers(highOutsideSessions: outside, highInSessions: inside, sleepHigh: sleep)
    }

    /// Skalans lägen: lugnt under 1, påslag 1–2, högt från 2.
    public enum Level: Equatable, Sendable {
        case calm, elevated, high
    }

    public static func level(_ v: Double, rules: Rules = Rules()) -> Level {
        if v >= rules.high { return .high }
        if v >= rules.elevated { return .elevated }
        return .calm
    }
}
