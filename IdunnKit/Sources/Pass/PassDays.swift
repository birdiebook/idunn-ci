import Foundation

/// BESLUT B163 · METOD M88
/// Veckan som den är: passen dag för dag, och tid och antal per typ. Ingen jämförelse med något annat (användaren
/// 2026-11-24: "vill inte ha någon jämförelse alls, bara visa vad som är"). Alla stoppade pass är med, också bastu
/// och dusch: de hör till appens syfte (spåret P) även om de inte räknas som träning i `PassWeek` (METOD M72).
public enum PassDays {
    /// METOD M88. Är passet med? Stoppat, av vilken typ som helst.
    public static func shows(_ p: Pass) -> Bool { p.stop != nil }

    /// METOD M88. Veckans sju dagar från måndagen `weekStart`, varje dag med sina pass i tidsordning (tidigast först).
    /// `dayOf` ger passets dag (dagar sedan 1970-01-01 i telefonens zon), som i `PassWeek`.
    public static func days(_ passes: [Pass], weekStart: Int, dayOf: (Pass) -> Int) -> [[Pass]] {
        var ut: [[Pass]] = Array(repeating: [], count: 7)
        for p in passes where shows(p) {
            let i = dayOf(p) - weekStart
            guard i >= 0, i < 7 else { continue }
            ut[i].append(p)
        }
        return ut.map { (d: [Pass]) -> [Pass] in d.sorted { (a: Pass, b: Pass) -> Bool in a.start < b.start } }
    }

    /// En typ under veckan: hur många pass, hur lång tid, och sträckan för passen ute.
    public struct KindTotal: Equatable, Sendable {
        /// Namnet som det står i appen: "Bastu", egna ord, "Steptest".
        public var name: String
        /// Den fasta typen, för ikonen; `nil` för egna ord, steptest och pass utan typ.
        public var kind: PassKind?
        public var isCustom: Bool
        public var isStepTest: Bool
        public var passes: Int
        public var seconds: TimeInterval
        public var meters: Double

        public init(name: String, kind: PassKind?, isCustom: Bool, isStepTest: Bool, passes: Int = 0,
                    seconds: TimeInterval = 0, meters: Double = 0) {
            self.name = name
            self.kind = kind
            self.isCustom = isCustom
            self.isStepTest = isStepTest
            self.passes = passes
            self.seconds = seconds
            self.meters = meters
        }
    }

    /// METOD M88. Passen i `days` dagar från `fromDay` per typ: flest pass först, vid lika längst tid, sedan namnet.
    /// Ett steptest är en egen typ; egna ord är en typ per ord.
    public static func kinds(_ passes: [Pass], fromDay: Int, days: Int = 7, dayOf: (Pass) -> Int) -> [KindTotal] {
        var perNamn: [String: KindTotal] = [:]
        for p in passes where shows(p) {
            let dag = dayOf(p)
            guard dag >= fromDay, dag < fromDay + days else { continue }
            let namn = p.isStepTest ? "Steptest" : p.kindName
            var t = perNamn[namn] ?? KindTotal(name: namn, kind: p.isStepTest || p.customKind != nil ? nil : p.kind,
                                               isCustom: !p.isStepTest && p.customKind != nil,
                                               isStepTest: p.isStepTest)
            t.passes += 1
            t.seconds += p.duration
            t.meters += PassRoute.distance(p.track ?? [])
            perNamn[namn] = t
        }
        return perNamn.values.sorted { (a: KindTotal, b: KindTotal) -> Bool in
            if a.passes != b.passes { return a.passes > b.passes }
            if a.seconds != b.seconds { return a.seconds > b.seconds }
            return a.name < b.name
        }
    }

    /// En vecka i listan över alla pass.
    public struct Week: Equatable, Sendable {
        /// Veckans måndag, dagar sedan 1970-01-01.
        public var weekStart: Int
        /// Veckans pass, senast först.
        public var passes: [Pass]
        public var seconds: TimeInterval { passes.reduce(0) { $0 + $1.duration } }

        public init(weekStart: Int, passes: [Pass]) {
            self.weekStart = weekStart
            self.passes = passes
        }
    }

    /// METOD M88. Alla stoppade pass i veckor, senaste veckan först och senaste passet först i varje vecka. Veckor
    /// utan pass är inte med.
    public static func weeks(_ passes: [Pass], dayOf: (Pass) -> Int) -> [Week] {
        var perVecka: [Int: [Pass]] = [:]
        for p in passes where shows(p) {
            perVecka[PassWeek.weekStart(day: dayOf(p)), default: []].append(p)
        }
        return perVecka.keys.sorted(by: >).map { (v: Int) -> Week in
            Week(weekStart: v, passes: (perVecka[v] ?? []).sorted { (a: Pass, b: Pass) -> Bool in a.start > b.start })
        }
    }
}
