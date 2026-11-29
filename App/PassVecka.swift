import SwiftUI
import Pass
import SleepNeed

/// BESLUT B134 · METOD M78
/// Träningen över tid på sidan Träningen. Fliken visar veckan som den är (`PassDays`, BESLUT B163).
enum PassVecka {
    /// BESLUT B134 · METOD M78. Perioden (vecka, fyra veckor, halvår, år) som `idag` ligger i, summerad per stapel.
    static func period(_ pass: [Pass], period: PassPeriod, maxpuls: Double?, idag: Int) -> PassPeriod.Overview {
        let klass: ((Int) -> Int)? = maxpuls.map { (m: Double) -> ((Int) -> Int) in
            { (bpm: Int) -> Int in PassLoad.zone(bpm: bpm, maxPulse: m) }
        }
        return period.overview(pass, day: idag,
                               dayOf: { (p: Pass) -> Int in KonditionModell.dag(för: p) },
                               load: { (p: Pass) -> Double in
                                   maxpuls.map { (m: Double) -> Double in PassLoad.load(p, maxPulse: m) } ?? 0
                               },
                               classify: klass)
    }
}
