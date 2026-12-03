import Foundation
import XCTest
@testable import Paslag

// Alla dygn nedan är påhittade (CLAUDE.md §Dataregeln). BESLUT B172, METOD M89.
// Pariteten: samma fall och samma tal som tools/tests/test_paslag.py (klassen ParitetMedSwift). Ändras ett fall där
// ändras det här.

// MARK: Hjälpare

private func floorDiv(_ a: Int, _ b: Int) -> Int {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
}

/// Zonen är fast UTC+1 i alla fall.
private let utcPlusOne: (Int) -> Int = { _ in 3600 }

/// Startdagen 2030-01-01 som dagnummer (dagar sedan 1970-01-01).
private let startDay = 21915

/// En deterministisk slump (SplitMix64) med Box–Muller för gauss, så att syftesproven får samma tal på varje maskin.
private struct SplitMix64 {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func gauss(_ mu: Double, _ sigma: Double) -> Double {
        let u1 = (Double(next() >> 11) + 0.5) / 9007199254740992.0
        let u2 = Double(next() >> 11) / 9007199254740992.0
        return mu + sigma * (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

// MARK: Pariteten med Python

private struct ParityCase {
    var minutes: [Paslag.Minute] = []
    var nights: [Paslag.Night] = []
    var sessions: [Paslag.Session] = []
}

/// Fyra påhittade dygn utan slump. Zonen UTC+1. Natten 23–07 med fönster om 5 min (`_paritetsfall`).
private func parityCase() -> ParityCase {
    var c = ParityCase()
    let stages = [Paslag.Stage.light, Paslag.Stage.deep, Paslag.Stage.light, Paslag.Stage.rem]
    for d in 0..<4 {
        let day = startDay + d
        let dag0 = day * 1440 - 60
        let on = (dag0 - 60) * 60
        let off = on + 8 * 3600
        var windows: [Paslag.Window] = []
        for k in 0..<96 {
            let a = on + k * 300
            let st = stages[(k / 6) % 4]
            let plus = (d == 3 && k >= 48) ? 6.0 : 0.0
            windows.append(Paslag.Window(
                start: a,
                pulse: 52.0 + Double(st) + Double(k % 5) * 0.5 + plus,
                lnR: 3.9 - 0.05 * Double(st) + Double(k % 7) * 0.03 - plus / 20,
                stage: st,
                awake: k % 23 == 0 ? 0.6 : 0.0,
                half: k < 48 ? 0 : 1))
        }
        c.nights.append(Paslag.Night(day: day, on: on, off: off, windows: windows))
        for m in (on / 60)..<(off / 60) {
            c.minutes.append(Paslag.Minute(minute: m, pulse: 52.0 + Double(m % 4),
                                           movement: 0.004 + Double(m % 3) * 0.001))
        }
        var pulse = 65.0
        for t in (7 * 60)..<(23 * 60) {
            let m = dag0 + t
            let movement: Double
            let target: Double
            if t % 120 < 15 {
                movement = 0.12 + Double(t % 3) * 0.02 + (d >= 2 ? 0.03 : 0.0)
                target = 92.0 + (d >= 2 ? 6.0 : 0.0)
            } else if t % 60 < 8 {
                movement = 0.03 + Double(t % 4) * 0.004
                target = 76.0
            } else if d == 3 && 15 * 60 <= t && t < 15 * 60 + 40 {
                movement = 0.006
                target = 95.0
            } else {
                movement = 0.006 + Double(t % 5) * 0.002
                target = 64.0 + Double(t % 7) * 0.5
            }
            pulse += (target - pulse) * 0.4
            c.minutes.append(Paslag.Minute(minute: m, pulse: pulse, movement: movement))
        }
    }
    let first = (startDay + 3) * 1440 - 60 + 18 * 60
    c.sessions = [Paslag.Session(start: first, end: first + 29)]
    return c
}

private let parityRules = Paslag.Rules(cellMin: 10, historyMin: 1000, recentDays: 1, nightMin: 5)

/// Kurvan för dygnet `startDay + plus`: (fallet, kurvan, dagen, dagens värden, dagens första Unix-minut).
private func parityDay(_ plus: Int) -> (ParityCase, Paslag.Curve, Int, [Int: Double], Int) {
    let c = parityCase()
    let day = startDay + plus
    let k = Paslag.curve(minutes: c.minutes, nights: c.nights, sessions: c.sessions, utcOffset: utcPlusOne,
                         rules: parityRules, days: [day])
    var today: [Int: Double] = [:]
    for (m, v) in k.values where floorDiv(m * 60 + 3600, 86400) == day { today[m] = v }
    return (c, k, day, today, day * 1440 - 60)
}

final class PaslagSmoothingTests: XCTestCase {
    // BESLUT B183. Samma fall som Utjamningen i tools/tests/test_paslag.py.
    func testGlidandeMedianCentrerad() {
        var v: [Int: Double] = [:]
        for m in 0..<40 { v[m] = m >= 20 ? 2.5 : 1.0 }
        v[10] = 3.0
        v[30] = nil
        let u: [Int: Double] = Paslag.smooth(v, window: 15)
        XCTAssertEqual(u[10], 1.0)
        XCTAssertEqual(u[35], 2.5)
        XCTAssertNil(u[30])
        XCTAssertEqual(Paslag.smooth(v, window: 0), v)
    }

    // BESLUT B187. Samma fall som test_nattens_fonster_behaller_sitt_varde i tools/tests/test_paslag.py.
    func testNattensFonsterBehallerSittVarde() {
        var v: [Int: Double] = [:]
        for m in 0..<40 { v[m] = (10..<15).contains(m) ? 2.5 : 1.0 }
        let u = Paslag.smooth(v, window: 15, keep: Set(10..<15))
        XCTAssertEqual(u[12], 2.5)
        XCTAssertEqual(u[16], 1.0)
        XCTAssertEqual(Paslag.smooth(v, window: 15)[12], 1.0)
    }
}

final class PaslagParityTests: XCTestCase {
    func testDagTva() throws {
        let (c, k, day, today, dag0) = parityDay(2)
        XCTAssertEqual(today.count, 1440)
        XCTAssertEqual(today.values.reduce(0, +), 1546.186972017285, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(today[dag0 + 542]), 1.1597592733073427, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(today[dag0 + 725]), 3.0)
        XCTAssertEqual(Paslag.dayNumbers(nights: c.nights, curve: k, day: day, rules: parityRules),
                       Paslag.DayNumbers(highOutsideSessions: 128, highInSessions: 0, sleepHigh: 0.0))
    }

    func testDagTreMedForskjutningen() throws {
        let (c, k, day, today, dag0) = parityDay(3)
        XCTAssertEqual(today.count, 1380)
        XCTAssertEqual(today.values.reduce(0, +), 1898.0605140968933, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(today[dag0 + 180]), 2.715179414542019, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(today[dag0 + 542]), 1.1597592733073427, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(today[dag0 + 725]), 1.1029200946835052, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(today[dag0 + 1090]), 1.2234681933381932, accuracy: 1e-9)
        let t = Paslag.dayNumbers(nights: c.nights, curve: k, day: day, rules: parityRules)
        XCTAssertEqual(t.highOutsideSessions, 42)
        XCTAssertEqual(t.highInSessions, 0)
        XCTAssertEqual(try XCTUnwrap(t.sleepHigh), 0.5714285714285714, accuracy: 1e-12)
    }
}

// MARK: Enhetsprov (som Python-proven)

final class PaslagUnitTests: XCTestCase {
    // MARK: Skalan

    func testRobustArMedianOchMAD() {
        let r = Paslag.robust([1.0, 2.0, 3.0, 4.0, 100.0])
        XCTAssertEqual(r.median, 3.0)
        XCTAssertEqual(r.sd, 1.4826, accuracy: 1e-12)
    }

    func testMedianAvDeTvaMittersta() {
        XCTAssertEqual(Paslag.median([4.0, 1.0, 3.0, 2.0]), 2.5)
    }

    func testKlippsTillNollOchTre() {
        let r = Paslag.Rules()
        XCTAssertEqual(Paslag.clip(-2.0, rules: r), 0.0)
        XCTAssertEqual(Paslag.clip(7.0, rules: r), 3.0)
        XCTAssertEqual(Paslag.clip(1.5, rules: r), 1.5)
    }

    func testSkalansLagen() {
        XCTAssertEqual(Paslag.level(0.99), .calm)
        XCTAssertEqual(Paslag.level(1.0), .elevated)
        XCTAssertEqual(Paslag.level(1.99), .elevated)
        XCTAssertEqual(Paslag.level(2.0), .high)
    }

    func testGolvDivisionenRundarMotMinusOandligheten() {
        XCTAssertEqual(floorDiv(-1, 86400), -1)
        XCTAssertEqual(Paslag.floorDiv(-1, 86400), -1)
        XCTAssertEqual(Paslag.floorDiv(-86400, 86400), -1)
        XCTAssertEqual(Paslag.floorDiv(86399, 86400), 0)
    }

    func testBisectRight() {
        let a = [1.0, 2.0, 2.0, 3.0]
        XCTAssertEqual(Paslag.upperBound(a, 0.5), 0)
        XCTAssertEqual(Paslag.upperBound(a, 2.0), 3)
        XCTAssertEqual(Paslag.upperBound(a, 9.0), 4)
    }

    // MARK: Natten

    func testFonstretsPulsOchLnRMSSD() throws {
        // 300 slag med RR 1000 ms och skillnaden ±20 ms: puls 60, RMSSD 20
        let beats: [(time: Double, rr: Double)] = (0..<300).map { (time: Double($0), rr: 1000.0) }
        let diffs: [(time: Double, ms: Double)] = (1..<300).map { (time: Double($0), ms: $0 % 2 != 0 ? 20.0 : -20.0) }
        let w = Paslag.windows(diffs: diffs, beats: beats, on: 0, off: 300,
                               epochs: Array(repeating: Paslag.Stage.deep, count: 10), epochS: 30)
        XCTAssertEqual(w.count, 1)
        XCTAssertEqual(try XCTUnwrap(w[0].pulse), 60.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(w[0].lnR), log(20.0), accuracy: 1e-12)
        XCTAssertEqual(w[0].stage, Paslag.Stage.deep)
        XCTAssertEqual(w[0].awake, 0.0)
    }

    func testForFaSlagGerIngetVarde() {
        let w = Paslag.windows(diffs: [(time: 1.0, ms: 5.0)], beats: [(time: 0.0, rr: 900.0), (time: 1.0, rr: 905.0)],
                               on: 0, off: 300, epochs: nil, epochS: 30)
        XCTAssertNil(w[0].pulse)
        XCTAssertNil(w[0].lnR)
        XCTAssertNil(w[0].stage)
    }

    func testMotSammaStadium() throws {
        // historiken: REM har högre puls än djup; en REM-natt som är som vanligt ger inget påslag
        var nights: [Paslag.Night] = []
        for d in 0..<10 {
            var f: [Paslag.Window] = []
            for i in 0..<12 {
                f.append(Paslag.Window(start: 1000 * d + i, pulse: 60.0 + Double(i % 3) * 0.5, lnR: 3.5,
                                       stage: Paslag.Stage.rem, awake: 0.0, half: 0))
            }
            for i in 0..<12 {
                f.append(Paslag.Window(start: 1000 * d + 500 + i, pulse: 50.0 + Double(i % 3) * 0.5, lnR: 4.2,
                                       stage: Paslag.Stage.deep, awake: 0.0, half: 0))
            }
            nights.append(Paslag.Night(day: d, on: 0, off: 0, windows: f))
        }
        let test = Paslag.Night(day: 10, on: 0, off: 0, windows: [
            Paslag.Window(start: 99999, pulse: 60.5, lnR: 3.5, stage: Paslag.Stage.rem, awake: 0.0, half: 0),
            Paslag.Window(start: 99998, pulse: 60.5, lnR: 3.5, stage: Paslag.Stage.deep, awake: 0.0, half: 0),
        ])
        let v = try XCTUnwrap(Paslag.nightValues(nights + [test])[10])
        XCTAssertEqual(try XCTUnwrap(v[99999]), Paslag.Rules().zeroNight)
        XCTAssertEqual(try XCTUnwrap(v[99998]), 3.0)
    }

    func testOverHelaNatten() throws {
        // BESLUT B187. Samma fall som test_over_hela_natten i tools/tests/test_paslag.py.
        var nights: [Paslag.Night] = []
        for d in 0..<10 {
            var f: [Paslag.Window] = []
            for i in 0..<12 {
                f.append(Paslag.Window(start: 1000 * d + i, pulse: 56.0 + Double(i % 3) * 0.5, lnR: 4.0,
                                       stage: Paslag.Stage.light, awake: 0.0, half: 0))
            }
            for i in 0..<12 {
                f.append(Paslag.Window(start: 1000 * d + 500 + i, pulse: 50.0 + Double(i % 3) * 0.5, lnR: 4.0,
                                       stage: Paslag.Stage.light, awake: 0.0, half: 1))
            }
            nights.append(Paslag.Night(day: d, on: 0, off: 0, windows: f))
        }
        let test = Paslag.Night(day: 10, on: 0, off: 0, windows: [
            Paslag.Window(start: 99999, pulse: 53.5, lnR: 4.0, stage: Paslag.Stage.light, awake: 0.0, half: 1),
        ])
        let whole = try XCTUnwrap(Paslag.nightValues(nights + [test])[10])
        XCTAssertEqual(try XCTUnwrap(whole[99999]), Paslag.Rules().zeroNight)
        let byHalf = try XCTUnwrap(Paslag.nightValues(nights + [test], rules: Paslag.Rules(nightByHalf: true))[10])
        XCTAssertEqual(try XCTUnwrap(byHalf[99999]), 1.25)
    }

    func testVaketFonsterRaknasInte() throws {
        var nights: [Paslag.Night] = []
        for d in 0..<3 {
            let f = (0..<12).map {
                Paslag.Window(start: $0, pulse: 55.0, lnR: 4.0, stage: Paslag.Stage.light, awake: 0.0, half: 0)
            }
            nights.append(Paslag.Night(day: d, on: 0, off: 0, windows: f))
        }
        let test = Paslag.Night(day: 3, on: 0, off: 0, windows: [
            Paslag.Window(start: 500, pulse: 80.0, lnR: 3.0, stage: Paslag.Stage.awake, awake: 0.9, half: 0),
        ])
        let v = try XCTUnwrap(Paslag.nightValues(nights + [test])[3])
        XCTAssertTrue(v.isEmpty)
    }

    func testNattUtanHistorikSaknasISvaret() {
        let n = Paslag.Night(day: 0, on: 0, off: 0, windows: [
            Paslag.Window(start: 0, pulse: 55.0, lnR: 4.0, stage: Paslag.Stage.light, awake: 0.0, half: 0),
        ])
        XCTAssertNil(Paslag.nightValues([n])[0])
    }

    // MARK: Dagen

    func testTabellenForklararRorelsen() throws {
        let r = Paslag.Rules(cellMin: 5, historyMin: 100)
        var points: [Paslag.Point] = []
        for i in 0..<200 { points.append((now: 0.01, before: 0.01, pulse: 60.0 + Double(i % 5))) }
        for i in 0..<200 { points.append((now: 0.20, before: 0.20, pulse: 95.0 + Double(i % 5))) }
        let model = try XCTUnwrap(Paslag.fit(points, rules: r))
        XCTAssertEqual(model.expected(now: 0.01, before: 0.01), 62.0)
        XCTAssertEqual(model.expected(now: 0.20, before: 0.20), 97.0)
    }

    func testForKortHistorikGerIngenModell() {
        let points = Array(repeating: (now: 0.01, before: 0.01, pulse: 60.0), count: 10)
        XCTAssertNil(Paslag.fit(points))
    }

    func testForskjutningenMatsMotStillheten() throws {
        // B170: tabellen ur historiken; de senaste dagarna ligger pulsen 3 slag högre i allt och 8 i rörelse
        var hist: [Paslag.Point] = Array(repeating: (now: 0.01, before: 0.01, pulse: 60.0), count: 1500)
        hist += Array(repeating: (now: 0.2, before: 0.2, pulse: 90.0), count: 1500)
        let model = try XCTUnwrap(Paslag.fit(hist))
        var recent: [Paslag.Point] = Array(repeating: (now: 0.01, before: 0.01, pulse: 63.0), count: 100)
        recent += Array(repeating: (now: 0.2, before: 0.2, pulse: 98.0), count: 100)
        let o = Paslag.shift(model, recent: recent)
        let lowest = try XCTUnwrap(o.keys.min())
        let highest = try XCTUnwrap(o.keys.max())
        XCTAssertEqual(try XCTUnwrap(o[lowest]), 0.0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(o[highest]), 5.0, accuracy: 1e-12, "bara skillnaden mot stillheten dras av")
        XCTAssertTrue(Paslag.shift(model, recent: Array(recent[0..<10])).isEmpty)
    }

    func testForskjutningenSlasAv() throws {
        var hist: [Paslag.Point] = Array(repeating: (now: 0.01, before: 0.01, pulse: 60.0), count: 1500)
        hist += Array(repeating: (now: 0.2, before: 0.2, pulse: 90.0), count: 1500)
        let model = try XCTUnwrap(Paslag.fit(hist))
        let recent: [Paslag.Point] = Array(repeating: (now: 0.2, before: 0.2, pulse: 99.0), count: 100)
        XCTAssertTrue(Paslag.shift(model, recent: recent, rules: Paslag.Rules(recentDays: 0)).isEmpty)
    }

    func testGlidandeForeUtanMinutenSjalv() throws {
        var m = (0..<5).map { Paslag.Minute(minute: $0, pulse: 60.0, movement: 0.0) }
        m.append(Paslag.Minute(minute: 5, pulse: 60.0, movement: 1.0))
        m.append(Paslag.Minute(minute: 6, pulse: 60.0, movement: 0.0))
        let g = Paslag.smoothedBefore(m, tau: 3.0)
        XCTAssertNil(g[0])
        XCTAssertEqual(try XCTUnwrap(g[5]), 0.0)
        XCTAssertEqual(try XCTUnwrap(g[6]), 1 - exp(-1.0 / 3.0), accuracy: 1e-12)
    }

    func testGlidandeForeStartarOmEfterGlapp() throws {
        let m = [Paslag.Minute(minute: 0, pulse: 60.0, movement: 1.0),
                 Paslag.Minute(minute: 1, pulse: 60.0, movement: nil),
                 Paslag.Minute(minute: 2, pulse: 60.0, movement: 0.0),
                 Paslag.Minute(minute: 30, pulse: 60.0, movement: 0.5)]
        let g = Paslag.smoothedBefore(m, tau: 3.0)
        // minuten utan rörelse hoppas över: minut 2 ser minut 0 (två minuter bort)
        XCTAssertEqual(try XCTUnwrap(g[2]), 1.0, accuracy: 1e-12)
        XCTAssertNil(g[30], "glappet på mer än 10 minuter startar om")
    }
}

// MARK: Syftesproven (docs/MAL-PASLAG.md, "Hur det mäts", del 1)

/// Dygnet för syftesproven: 28 påhittade dygn, ett provdygn med en bastu, en promenad, en trappa, stillhet med förhöjd
/// puls och ett stående, en lugn natt och en natt med förhöjd puls och sänkt ln RMSSD (`syftesprov`).
private struct Purpose {
    var curve: Paslag.Curve
    var day: Int
    var dag0: Int
    var calm: Paslag.Night
    var high: Paslag.Night
}

private let purposeSegments: [String: (Int, Int)] = [
    "bastu": (9 * 60, 9 * 60 + 30), "promenad": (11 * 60 + 30, 12 * 60), "trappa": (13 * 60 + 30, 13 * 60 + 34),
    "stilla_hog": (15 * 60 + 30, 16 * 60), "sta": (17 * 60 + 20, 17 * 60 + 35),
]

/// (rörelse, målpuls) för minuten t efter lokal midnatt en vanlig dag (`_vardag`).
private func everyday(_ t: Int, _ rnd: inout SplitMix64) -> (movement: Double, target: Double) {
    if t % 120 < 15 { return (0.15 + rnd.gauss(0, 0.02), 92.0) }      // en promenad varannan timme
    if t % 120 < 18 { return (0.25, 105.0) }                           // trappan efter
    if t % 60 < 10 { return (0.03 + abs(rnd.gauss(0, 0.005)), 77.0) } // står en stund varje timme
    return (0.008 + abs(rnd.gauss(0, 0.003)), 65.0)
}

/// Natt med cykler om 90 minuter: lätt, djup, lätt, REM. REM har högre puls och lägre HRV än djup (`_pahittad_natt`).
private func fakeNight(day: Int, on: Int, off: Int, _ rnd: inout SplitMix64, pulsePlus: Double = 0.0,
                       lnRPlus: Double = 0.0) -> Paslag.Night {
    var windows: [Paslag.Window] = []
    var k = 0
    while on + (k + 1) * 300 <= off {
        let a = on + k * 300
        let phase = (k * 5) % 90
        let st = phase < 30 ? Paslag.Stage.light : phase < 55 ? Paslag.Stage.deep
            : phase < 70 ? Paslag.Stage.light : Paslag.Stage.rem
        let level: (Double, Double)
        switch st {
        case Paslag.Stage.deep: level = (51.0, 4.1)
        case Paslag.Stage.rem: level = (57.0, 3.6)
        default: level = (54.0, 3.8)
        }
        let pulse = level.0 + pulsePlus + rnd.gauss(0, 1.5)
        let lnR = level.1 + lnRPlus + rnd.gauss(0, 0.12)
        windows.append(Paslag.Window(start: a, pulse: pulse, lnR: lnR, stage: st, awake: 0.0,
                                     half: Double(a + 150) < Double(on + off) / 2 ? 0 : 1))
        k += 1
    }
    return Paslag.Night(day: day, on: on, off: off, windows: windows)
}

/// 28 påhittade dygn: natt 23–07 med stadier, dag med stillhet, stående, promenader och trappor. Pulsen följer
/// rörelsen med en tröghet (första ordningen, cirka 2 minuter) (`_pahittad_historik`).
private func fakeHistory(days: Int, seed: UInt64, start: Int) -> ([Paslag.Minute], [Paslag.Night]) {
    var rnd = SplitMix64(seed: seed)
    var minutes: [Paslag.Minute] = []
    var nights: [Paslag.Night] = []
    for d in 0..<days {
        let dag0 = (start + d) * 1440 - 60
        let on = (dag0 - 60) * 60
        let off = on + 8 * 3600
        nights.append(fakeNight(day: start + d, on: on, off: off, &rnd))
        for m in dag0..<(dag0 + 1440) where on / 60 <= m && m < off / 60 {
            minutes.append(Paslag.Minute(minute: m, pulse: 52 + rnd.gauss(0, 2), movement: 0.005))
        }
        var pulse = 65.0
        for m in (off / 60)..<(dag0 + 1380) {
            let t = (m - dag0) % 1440
            let e = everyday(t, &rnd)
            pulse += (e.target - pulse) * 0.4
            minutes.append(Paslag.Minute(minute: m, pulse: pulse + rnd.gauss(0, 2.5), movement: e.movement))
        }
    }
    return (minutes, nights)
}

private func makePurpose() -> Purpose {
    let (history, nights) = fakeHistory(days: 28, seed: 7, start: startDay)
    var rnd = SplitMix64(seed: 99)
    let day = startDay + 28
    let dag0 = day * 1440 - 60
    func inSegment(_ t: Int, _ name: String) -> Bool {
        let s = purposeSegments[name]!
        return s.0 <= t && t < s.1
    }
    var testDay: [Paslag.Minute] = []
    var pulse = 65.0
    for t in (7 * 60)..<(23 * 60) {
        var movement = 0.008 + abs(rnd.gauss(0, 0.003))
        var target = 65.0
        if inSegment(t, "bastu") {
            movement = 0.006
            target = 110.0
        } else if inSegment(t, "promenad") {
            movement = 0.15 + rnd.gauss(0, 0.02)
            target = 92.0
        } else if inSegment(t, "trappa") {
            movement = 0.25
            target = 105.0
        } else if inSegment(t, "stilla_hog") {
            target = 90.0
        } else if inSegment(t, "sta") {
            movement = 0.03 + abs(rnd.gauss(0, 0.005))
            target = 77.0
        }
        pulse += (target - pulse) * 0.4
        testDay.append(Paslag.Minute(minute: dag0 + t, pulse: pulse + rnd.gauss(0, 2.5), movement: movement))
    }
    let calmOn = (dag0 - 60) * 60
    let calm = fakeNight(day: day, on: calmOn, off: calmOn + 8 * 3600, &rnd)
    let high = fakeNight(day: day + 1, on: calmOn + 86400, off: calmOn + 86400 + 8 * 3600, &rnd,
                         pulsePlus: 8.0, lnRPlus: -0.45)
    // bastun ges som ett pass (i appen märker knuten K3 den, BESLUT B159)
    let b = purposeSegments["bastu"]!
    let sessions = [Paslag.Session(start: dag0 + b.0, end: dag0 + b.1 - 1)]
    let curve = Paslag.curve(minutes: history + testDay, nights: nights + [calm, high], sessions: sessions,
                             utcOffset: utcPlusOne, rules: Paslag.Rules(), days: [day, day + 1])
    return Purpose(curve: curve, day: day, dag0: dag0, calm: calm, high: high)
}

final class PaslagPurposeTests: XCTestCase {
    private static let purpose = makePurpose()

    /// Andelen minuter i högt påslag (≥ 2) för t = a + from ..< b; NaN när ingen minut har värde.
    private func share(_ a: Int, _ b: Int, from: Int = 0) -> Double {
        let p = PaslagPurposeTests.purpose
        var n = 0, high = 0
        for t in stride(from: a + from, to: b, by: 1) {
            if let v = p.curve.values[p.dag0 + t] {
                n += 1
                if v >= Paslag.Rules().high { high += 1 }
            }
        }
        return n == 0 ? Double.nan : Double(high) / Double(n)
    }

    /// Andelen högt över nattens fönster (ev. bara ett stadium), minuter med värde.
    private func nightShare(_ n: Paslag.Night, stage: Int? = nil) -> Double {
        let p = PaslagPurposeTests.purpose
        var count = 0, high = 0
        for w in n.windows where stage == nil || w.stage == stage {
            for m in (w.start / 60)..<(w.start / 60 + 5) {
                if let v = p.curve.values[m] {
                    count += 1
                    if v >= Paslag.Rules().high { high += 1 }
                }
            }
        }
        return count == 0 ? Double.nan : Double(high) / Double(count)
    }

    func testBastuHogtOchIPass() {
        let p = PaslagPurposeTests.purpose
        let b = purposeSegments["bastu"]!
        let a = share(b.0, b.1, from: 3)
        XCTAssertGreaterThanOrEqual(a, 0.5, "bastun ska synas efter 3 minuter")
        XCTAssertTrue(p.curve.inSession.contains(p.dag0 + b.0 + 5), "bastun är ett pass")
    }

    func testPromenadInteHogtEfter5Min() {
        let s = purposeSegments["promenad"]!
        XCTAssertLessThanOrEqual(share(s.0, s.1, from: 5), 0.1)
    }

    func testTrappaInteHogtEfter3Min() {
        let s = purposeSegments["trappa"]!
        XCTAssertLessThanOrEqual(share(s.0, s.1 + 5, from: 3), 0.2)
    }

    func testStillaMedForhojdPulsHogt() {
        let s = purposeSegments["stilla_hog"]!
        XCTAssertGreaterThanOrEqual(share(s.0, s.1, from: 3), 0.8)
    }

    func testResaSigOchStaInteHogt() {
        let s = purposeSegments["sta"]!
        XCTAssertLessThanOrEqual(share(s.0, s.1, from: 2), 0.1)
    }

    func testLugnNattMestLugn() {
        XCTAssertLessThanOrEqual(nightShare(PaslagPurposeTests.purpose.calm), 0.1)
    }

    func testNattMedForhojdPulsOchSanktRMSSDHogt() {
        XCTAssertGreaterThanOrEqual(nightShare(PaslagPurposeTests.purpose.high), 0.5)
    }

    func testREMIEnVanligNattInteHogt() {
        XCTAssertLessThanOrEqual(nightShare(PaslagPurposeTests.purpose.calm, stage: Paslag.Stage.rem), 0.1)
    }
}
