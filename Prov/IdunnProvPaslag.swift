// RITAR PÅSLAGET TILL PNG (BESLUT B173, METOD M89): kortet ensamt, kortet på sin plats på Morgon, sidan med dygnet i
// detalj och dygnen bakåt, och samma morgon utan påslag (kortet ritas bara när kurvan finns, B65). Kurvorna räknas av
// IdunnKits `Paslag.curve` ur påhittade dygn (28 dygn historik före varje dygn, en provdag med en bastu, en promenad,
// en stilla period med förhöjd puls och en kväll) och görs till värden av `PaslagDag.ur`, som appen gör.
//
// DATAN ÄR PÅHITTAD (egen seedad slump, samma generator som syftesproven i PaslagTests; testmålen ser inte varandra).
// Riktig hälsodata får aldrig in här — CLAUDE.md §Dataregeln. Egen klass och egna ritverktyg, som IdunnProvH23.

import XCTest
import SwiftUI
import UIKit
import DemoData
import HeartRate
import Night
import Pass
import Paslag
import WhoopFrames
@testable import Idunn

// MARK: Påhittade dygn

/// En deterministisk slump (SplitMix64) med Box–Muller för gauss, kopierad ur PaslagTests.
private struct PaslagSlump {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func gauss(_ mu: Double, _ sigma: Double) -> Double {
        let u1: Double = (Double(next() >> 11) + 0.5) / 9007199254740992.0
        let u2: Double = Double(next() >> 11) / 9007199254740992.0
        return mu + sigma * (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

/// (rörelse, målpuls) för minuten t efter lokal midnatt en vanlig dag.
private func paslagVardag(_ t: Int, _ rnd: inout PaslagSlump) -> (movement: Double, target: Double) {
    if t % 120 < 15 { return (movement: 0.15 + rnd.gauss(0, 0.02), target: 92.0) }
    if t % 120 < 18 { return (movement: 0.25, target: 105.0) }
    if t % 60 < 10 { return (movement: 0.03 + abs(rnd.gauss(0, 0.005)), target: 77.0) }
    return (movement: 0.008 + abs(rnd.gauss(0, 0.003)), target: 65.0)
}

/// Natt med cykler om 90 minuter: lätt, djup, lätt, REM. REM har högre puls och lägre HRV än djup.
private func paslagNatt(day: Int, on: Int, off: Int, _ rnd: inout PaslagSlump) -> Paslag.Night {
    var windows: [Paslag.Window] = []
    var k: Int = 0
    while on + (k + 1) * 300 <= off {
        let a: Int = on + k * 300
        let phase: Int = (k * 5) % 90
        var st: Int = Paslag.Stage.light
        if phase >= 30 && phase < 55 {
            st = Paslag.Stage.deep
        } else if phase >= 70 {
            st = Paslag.Stage.rem
        }
        let nivå: (Double, Double)
        switch st {
        case Paslag.Stage.deep: nivå = (51.0, 4.1)
        case Paslag.Stage.rem: nivå = (57.0, 3.6)
        default: nivå = (54.0, 3.8)
        }
        let puls: Double = nivå.0 + rnd.gauss(0, 1.5)
        let lnR: Double = nivå.1 + rnd.gauss(0, 0.12)
        let halva: Int = Double(a + 150) < Double(on + off) / 2 ? 0 : 1
        windows.append(Paslag.Window(start: a, pulse: puls, lnR: lnR, stage: st, awake: 0.0, half: halva))
        k += 1
    }
    return Paslag.Night(day: day, on: on, off: off, windows: windows)
}

/// Provdagens händelser, i minuter efter lokal midnatt.
private enum PaslagProvdag {
    static let bastu: ClosedRange<Int> = (9 * 60)...(9 * 60 + 29)
    static let promenad: ClosedRange<Int> = (11 * 60 + 30)...(11 * 60 + 59)
    static let stillaHögt: ClosedRange<Int> = (15 * 60 + 30)...(15 * 60 + 59)
    static let kväll: ClosedRange<Int> = (20 * 60 + 30)...(20 * 60 + 59)
    /// Provdagens axel slutar här (som "nu" en kväll).
    static let slut: Int = 23 * 60
    /// BESLUT B185. Bandet av: inga minuter alls (40 minuter).
    static let bandetAv: Range<Int> = (13 * 60)..<(13 * 60 + 40)
    /// BESLUT B185. Bandet på men pulsen saknas (20 minuter): linjen dras över luckan.
    static let utanPuls: Range<Int> = (18 * 60)..<(18 * 60 + 20)
}

/// Ett dygns sida (`PaslagSida`) ur påhittade dygn: 42 dygn före `dag` så att varje dygn av de 14 har 28 dygn bakom sig.
/// Var fjärde dygn har en bastu klockan 17 (ett pass), var femte en orolig kvällsstund utanför pass.
private func paslagSida(dag: Int, luckor: Bool = false) -> PaslagSida? {
    let antal: Int = 42
    let första: Int = dag - antal
    let zon: Int = 3600
    var rnd: PaslagSlump = PaslagSlump(seed: 7)
    var minuter: [Paslag.Minute] = []
    var nätter: [Paslag.Night] = []
    var pass: [Paslag.Session] = []
    for i in 0..<antal {
        let d: Int = första + i
        let dag0: Int = d * 1440 - 60
        let on: Int = (dag0 - 60) * 60
        let off: Int = on + 8 * 3600
        nätter.append(paslagNatt(day: d, on: on, off: off, &rnd))
        for m in dag0..<(off / 60) {
            minuter.append(Paslag.Minute(minute: m, pulse: 52 + rnd.gauss(0, 2), movement: 0.005))
        }
        let bastu: Bool = d % 4 == 1
        let orolig: Bool = d % 5 == 2
        if bastu { pass.append(Paslag.Session(start: dag0 + 17 * 60, end: dag0 + 17 * 60 + 29)) }
        var puls: Double = 65.0
        for m in (off / 60)..<(dag0 + 1380) {
            let t: Int = m - dag0
            var e: (movement: Double, target: Double) = paslagVardag(t, &rnd)
            if bastu && t >= 17 * 60 && t < 17 * 60 + 30 {
                e = (movement: 0.006, target: 110.0)
            } else if orolig && t >= 20 * 60 && t < 20 * 60 + 30 {
                e = (movement: 0.006, target: 92.0)
            }
            puls += (e.target - puls) * 0.4
            minuter.append(Paslag.Minute(minute: m, pulse: puls + rnd.gauss(0, 2.5), movement: e.movement))
        }
    }

    // Provdagen: morgonens natt, en bastu och en promenad som pass, en stilla period med förhöjd puls och kvällen.
    let dag0: Int = dag * 1440 - 60
    let on: Int = (dag0 - 60) * 60
    nätter.append(paslagNatt(day: dag, on: on, off: on + 8 * 3600, &rnd))
    // BESLUT B185. Timmen före nattens början har bandets poster (utan slump), så att provdagens axel inte börjar med ett
    // tomt fält som bandet av.
    for m in (dag0 - 60)..<dag0 {
        minuter.append(Paslag.Minute(minute: m, pulse: 52, movement: 0.005))
    }
    for m in dag0..<(dag0 + 420) {
        minuter.append(Paslag.Minute(minute: m, pulse: 52 + rnd.gauss(0, 2), movement: 0.005))
    }
    var puls: Double = 65.0
    for t in (7 * 60)..<PaslagProvdag.slut {
        var rörelse: Double = 0.008 + abs(rnd.gauss(0, 0.003))
        var mål: Double = 65.0
        if PaslagProvdag.bastu.contains(t) {
            rörelse = 0.006
            mål = 110.0
        } else if PaslagProvdag.promenad.contains(t) {
            rörelse = 0.15 + rnd.gauss(0, 0.02)
            mål = 92.0
        } else if PaslagProvdag.stillaHögt.contains(t) {
            mål = 90.0
        } else if PaslagProvdag.kväll.contains(t) {
            mål = 80.0
        }
        puls += (mål - puls) * 0.4
        let slump: Double = rnd.gauss(0, 2.5)
        if luckor && PaslagProvdag.bandetAv.contains(t) { continue }
        let saknas: Bool = luckor && PaslagProvdag.utanPuls.contains(t)
        minuter.append(Paslag.Minute(minute: dag0 + t, pulse: saknas ? nil : puls + slump, movement: rörelse))
    }
    pass.append(Paslag.Session(start: dag0 + PaslagProvdag.bastu.lowerBound, end: dag0 + PaslagProvdag.bastu.upperBound))
    pass.append(Paslag.Session(start: dag0 + PaslagProvdag.promenad.lowerBound,
                               end: dag0 + PaslagProvdag.promenad.upperBound))

    let dagar: Set<Int> = Set((dag - 14)...dag)
    let kurva: Paslag.Curve = Paslag.curve(minutes: minuter, nights: nätter, sessions: pass,
                                           utcOffset: { (_: Int) -> Int in zon }, rules: Paslag.Rules(), days: dagar)

    func dygn(_ d: Int) -> PaslagDag? {
        let nolla: Int = d * 1440 - 60
        let start: Int = nolla - 60
        var märken: [PaslagDag.Passmärke] = []
        if d == dag {
            märken.append(PaslagDag.Passmärke(start: nolla + PaslagProvdag.bastu.lowerBound,
                                              slut: nolla + PaslagProvdag.bastu.upperBound, namn: "Bastu",
                                              symbol: PassFormat.symbol(PassKind.bastu)))
            märken.append(PaslagDag.Passmärke(start: nolla + PaslagProvdag.promenad.lowerBound,
                                              slut: nolla + PaslagProvdag.promenad.upperBound, namn: "Promenad",
                                              symbol: PassFormat.symbol(PassKind.promenad)))
        } else if d % 4 == 1 {
            märken.append(PaslagDag.Passmärke(start: nolla + 17 * 60, slut: nolla + 17 * 60 + 29, namn: "Bastu",
                                              symbol: PassFormat.symbol(PassKind.bastu)))
        }
        return PaslagDag.ur(curve: kurva, dag: WakeDay(daysSince1970: d), start: start,
                            slut: nolla + (d == dag ? PaslagProvdag.slut : 1380), sömn: [start...(start + 480)],
                            pass: märken, nätter: nätter, dagnummer: d, zon: zon)
    }

    guard let idag = dygn(dag) else { return nil }
    var bakåt: [PaslagDag] = []
    for d in (dag - 13)..<dag {
        if let x = dygn(d) { bakåt.append(x) }
    }
    return PaslagSida(idag: idag, bakåt: bakåt)
}


// MARK: Appens väg (BESLUT B174, B52-mönstret)

/// Bandets sekunder för `[från, till)` (Unix-sekunder, hela minuter) ur samma påhittade dygn som `paslagSida`, i stället
/// för ur dygnsfilerna: en minut är 60 sekunder med en jämn puls och en arm som växlar ±rörelse/2 i x, så att |Δg| blir
/// minutens rörelse. Hudens temperatur stiger fyra grader i bastun (knuten K3 ser den). Som `PaslagRakning.läsSekunder`.
private func paslagSekunder(från: Int, till: Int, zon: Int, provdag: Int) -> [PassSuggestions.Second] {
    var rnd: PaslagSlump = PaslagSlump(seed: UInt64(truncatingIfNeeded: från) &+ 99)
    var ut: [PassSuggestions.Second] = []
    var puls: Double = 65.0
    var m: Int = från / 60
    while m < till / 60 {
        let d: Int = PaslagRakning.golv(m * 60 + zon, 86400)
        let t: Int = m - (d * 86400 - zon) / 60
        var rörelse: Double = 0.005
        var mål: Double = 52.0
        var hud: Double = 33.0
        if t >= 420 && t < 1380 {
            let v: (movement: Double, target: Double) = paslagVardag(t, &rnd)
            rörelse = v.movement
            mål = v.target
            if d == provdag {
                if PaslagProvdag.bastu.contains(t) {
                    rörelse = 0.006
                    mål = 110.0
                    hud = 37.5
                } else if PaslagProvdag.promenad.contains(t) {
                    rörelse = 0.15 + rnd.gauss(0, 0.02)
                    mål = 92.0
                } else if PaslagProvdag.stillaHögt.contains(t) {
                    rörelse = 0.008
                    mål = 90.0
                } else if PaslagProvdag.kväll.contains(t) {
                    rörelse = 0.006
                    mål = 80.0
                }
            } else if d % 4 == 1 && t >= 17 * 60 && t < 17 * 60 + 30 {
                rörelse = 0.006
                mål = 110.0
                hud = 37.5
            } else if d % 5 == 2 && t >= 20 * 60 && t < 20 * 60 + 30 {
                rörelse = 0.006
                mål = 92.0
            }
        }
        puls += (mål - puls) * 0.4
        let slag: Int = Int((puls + rnd.gauss(0, 1.5)).rounded())
        let amp: Double = max(0, rörelse) / 2
        for s in 0..<60 {
            let x: Double = s % 2 == 0 ? amp : -amp
            ut.append(PassSuggestions.Second(time: m * 60 + s, pulse: slag, x: x, y: 0, z: 1, skinTemperature: hud))
        }
        m += 1
    }
    return ut
}

// MARK: Provet

@MainActor
final class IdunnProvPaslag: XCTestCase {

    static let ut = "/tmp/idun_prov"
    static let bredd: CGFloat = 393

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(atPath: Self.ut, withIntermediateDirectories: true)
    }

    func test1Paslag() throws {
        let d = try IdunnProv.laddaDemo()
        let nätter: [Trends.IdunNight] = d.summaries.compactMap(\.idunNight) + d.history
        let värden: Trends.Values = Trends.idunValues(nätter)
        let dagar: [MorningCard.Day] = MorningCard.days(idun: värden)
        let kort: MorningCard.Day = try XCTUnwrap(dagar.last)
        let dag: WakeDay = kort.day
        let senaste: NightSummary = try XCTUnwrap(MorningCardView.nights(d.summaries)[dag])
        let paket: NightLoader.CurveBundle? = d.bundles[dag]

        let sida: PaslagSida = try XCTUnwrap(paslagSida(dag: dag.daysSince1970), "stressens sida för provdagen")
        XCTAssertEqual(sida.bakåt.count, 13, "13 dygn bakåt och dagen själv")
        XCTAssertTrue(sida.idag.punkter.count > 100, "kurvan har många punkter")
        XCTAssertEqual(sida.idag.minuterPerNivå.count, 3)
        XCTAssertTrue(sida.idag.tal.highInSessions > 0, "bastun syns som hög stress i passet")
        XCTAssertNotNil(sida.idag.tal.sleepHigh, "morgonens natt finns")
        print("PROV: stress \(sida.idag.punkter.count) punkter, högt utanför pass \(sida.idag.tal.highOutsideSessions) min, "
              + "i pass \(sida.idag.tal.highInSessions) min, ur påhittade dygn")

        try rendera(PaslagKort(dag: sida.idag).padding(.horizontal, 16).padding(.vertical, 8), namn: "paslag-kort")
        try rendera(MorningCardStack(card: kort, summary: senaste, bundle: paket)
                        .environment(\.paslag, [dag: sida]),
                    namn: "paslag-morgon")
        try fånga(NavigationStack { PaslagSkarm(sida: sida) }, namn: "paslag-sida", höjd: 1_500)
        try rendera(MorningCardStack(card: kort, summary: senaste, bundle: paket), namn: "paslag-morgon-utan")
    }


    /// BESLUT B185. Luckorna och markeringen: ett dygn med bandet av i 40 minuter (inga minuter alls) och 20 minuter utan puls
    /// (minuterna finns). `av` ska hålla den första och inte den andra; kortet visar det tomma fältet och den fyllda
    /// luckan, och en markering i bastun ritas på kortet och sidan (mätaren följer den).
    func test4PaslagLuckor() throws {
        let d = try IdunnProv.laddaDemo()
        let nätter: [Trends.IdunNight] = d.summaries.compactMap(\.idunNight) + d.history
        let dagar: [MorningCard.Day] = MorningCard.days(idun: Trends.idunValues(nätter))
        let kort: MorningCard.Day = try XCTUnwrap(dagar.last)
        let dag: Int = kort.day.daysSince1970

        let sida: PaslagSida = try XCTUnwrap(paslagSida(dag: dag, luckor: true), "stressens sida med luckor")
        let nolla: Int = dag * 1440 - 60
        let a: ClosedRange<Int> = (nolla + PaslagProvdag.bandetAv.lowerBound)...(nolla + PaslagProvdag.bandetAv.upperBound - 1)
        let b: ClosedRange<Int> = (nolla + PaslagProvdag.utanPuls.lowerBound)...(nolla + PaslagProvdag.utanPuls.upperBound - 1)
        XCTAssertTrue(sida.idag.av.contains { (r: ClosedRange<Int>) -> Bool in
            r.lowerBound <= a.lowerBound && r.upperBound >= a.upperBound
        }, "bandet av i 40 minuter finns i av")
        XCTAssertFalse(sida.idag.av.contains { (r: ClosedRange<Int>) -> Bool in r.overlaps(b) },
                       "minuter utan puls är inte bandet av")
        XCTAssertEqual(sida.idag.av.count, 1, "bara den ena luckan")

        // Värdet vid en tid: bandet av i det tomma fältet, linjär mellan punkterna i den fyllda luckan.
        XCTAssertEqual(sida.idag.vid(minut: Double(a.lowerBound + 10)), PaslagDag.Läge.av)
        if case .värde(let x)? = sida.idag.vid(minut: Double(b.lowerBound + 10)) {
            XCTAssertTrue(x >= 0 && x <= 3, "värdet i den fyllda luckan ligger på skalan")
        } else {
            XCTFail("den fyllda luckan har ett värde")
        }
        XCTAssertEqual(PaslagDag.avPerioder(dayOf: [0: 1, 1: 1, 12: 1, 13: 1], start: 0, slut: 14), [2...11])
        XCTAssertEqual(PaslagDag.avPerioder(dayOf: [0: 1, 1: 1, 10: 1], start: 0, slut: 11), [])
        print("PROV: stress luckor: \(sida.idag.av.count) period med bandet av, \(sida.idag.punkter.count) punkter")

        let tid: Date = Date(timeIntervalSince1970: Double((nolla + PaslagProvdag.bastu.lowerBound + 15) * 60))
        try rendera(PaslagKort(dag: sida.idag).padding(.horizontal, 16).padding(.vertical, 8), namn: "paslag-kort-luckor")
        try rendera(PaslagKort(dag: sida.idag, förvald: tid).padding(.horizontal, 16).padding(.vertical, 8),
                    namn: "paslag-kort-markerad")
        try fånga(NavigationStack { PaslagSkarm(sida: sida, förvald: tid) }, namn: "paslag-sida-markerad", höjd: 1_500)
    }

    /// BESLUT B174. Appens väg: `PaslagRakning.sidor` räknar ur sekunder och nätter som läsarna ger (påhittade här, ingen
    /// cache), och Morgon ritas ur det den gav. Nattens väg ur ett resultat (`nattUr`) prövas på den påhittade K18-natten.
    func test2PaslagVag() throws {
        let d = try IdunnProv.laddaDemo()
        let nätter: [Trends.IdunNight] = d.summaries.compactMap(\.idunNight) + d.history
        let dagar: [MorningCard.Day] = MorningCard.days(idun: Trends.idunValues(nätter))
        let kort: MorningCard.Day = try XCTUnwrap(dagar.last)
        let dag: WakeDay = kort.day
        let senaste: NightSummary = try XCTUnwrap(MorningCardView.nights(d.summaries)[dag])
        let paket: NightLoader.CurveBundle? = d.bundles[dag]

        // Nattens väg ur ett resultat: fönster ur slagen och stadierna.
        let natt: PaslagNattCache = try XCTUnwrap(PaslagRakning.nattUr(result: d.latestK18), "fönster ur den påhittade natten")
        XCTAssertTrue(natt.off > natt.on, "sömnperioden")
        XCTAssertTrue(natt.fönster.count > 50, "fönster om fem minuter över natten")
        XCTAssertTrue(natt.fönster.contains { (w: PaslagFönsterCache) -> Bool in w.puls != nil && w.lnR != nil }, "puls och HRV")

        let zon: Int = 3600
        let nu: Date = Date(timeIntervalSince1970: Double(dag.daysSince1970 * 86400 - zon + 23 * 3600))
        let nolla: Int = dag.daysSince1970 * 86400 - zon
        let passen: [Pass] = [
            Pass(start: Date(timeIntervalSince1970: Double(nolla + PaslagProvdag.bastu.lowerBound * 60)),
                 stop: Date(timeIntervalSince1970: Double(nolla + (PaslagProvdag.bastu.upperBound + 1) * 60)),
                 kind: PassKind.bastu),
            Pass(start: Date(timeIntervalSince1970: Double(nolla + PaslagProvdag.promenad.lowerBound * 60)),
                 stop: Date(timeIntervalSince1970: Double(nolla + (PaslagProvdag.promenad.upperBound + 1) * 60)),
                 kind: PassKind.promenad),
        ]
        var rnd: PaslagSlump = PaslagSlump(seed: 7)
        let utfall: PaslagUtfall = PaslagRakning.sidor(
            summaries: d.summaries, passen: passen, now: nu,
            utcOffset: { (_: Int) -> Int in zon }, mapp: nil,
            läsSekunder: { (a: Date, b: Date) -> [PassSuggestions.Second] in
                paslagSekunder(från: Int(a.timeIntervalSince1970), till: Int(b.timeIntervalSince1970), zon: zon,
                               provdag: dag.daysSince1970)
            },
            läsNatt: { (s: NightSummary, _: Date) -> PaslagNattCache? in
                guard let wd = s.wakeDay else { return nil }
                let dag0: Int = wd.daysSince1970 * 1440 - 60
                let on: Int = (dag0 - 60) * 60
                let n: Paslag.Night = paslagNatt(day: wd.daysSince1970, on: on, off: on + 8 * 3600, &rnd)
                let f: [PaslagFönsterCache] = n.windows.map { (w: Paslag.Window) -> PaslagFönsterCache in
                    PaslagFönsterCache(start: w.start, puls: w.pulse, lnR: w.lnR, stadium: w.stage, vaken: w.awake,
                                       halva: w.half)
                }
                return PaslagNattCache(on: n.on, off: n.off, fönster: f)
            },
            tidszon: TimeZone(secondsFromGMT: zon) ?? TimeZone.current)
        let sidor: [WakeDay: PaslagSida] = utfall.sidor

        let sida: PaslagSida = try XCTUnwrap(sidor[dag], "stressens sida för morgonen")
        XCTAssertTrue(sida.idag.punkter.count > 100, "kurvan har punkter")
        XCTAssertFalse(sida.bakåt.isEmpty, "dygn bakåt")
        XCTAssertTrue(sida.idag.pass.contains { (m: PaslagDag.Passmärke) -> Bool in m.namn == "Bastu" && m.symbol != nil },
                      "det sparade passet står med namn och symbol")
        print("PROV: stress appens väg \(sida.idag.punkter.count) punkter, \(sida.bakåt.count) dygn bakåt, högt utanför pass "
              + "\(sida.idag.tal.highOutsideSessions) min, i pass \(sida.idag.tal.highInSessions) min, ur påhittade dygn")

        try rendera(MorningCardStack(card: kort, summary: senaste, bundle: paket).environment(\.paslag, sidor),
                    namn: "vag-paslag")

        // BESLUT B190. Bastuns egna symbol går att läsa ur appens tillgångar (annars ritas flamman).
        XCTAssertNotNil(UIImage(named: "bastu"), "bastuns egna symbol")
        print("PROV: bastuns symbol \(UIImage(named: "bastu") == nil ? "saknas" : "finns")")
        // BESLUT B187. Dagens pass som rader ovanför stressen, ur samma påhittade pass.
        let morgonPass: MorgonPass = MorgonPass(saved: passen, maxpuls: 185)
        XCTAssertEqual(morgonPass.dag(dag.daysSince1970).count, 2, "bastun och promenaden står på morgonens dag")
        try rendera(MorningCardStack(card: kort, summary: senaste, bundle: paket)
                        .environment(\.paslag, sidor)
                        .environment(\.morgonPass, morgonPass),
                    namn: "vag-paslag-pass")
    }

    /// BESLUT B174. Den riktiga läsvägen: påhittade dygn skrivs som filer i appens mapp (som `IdunnProvVag.skrivDygn`),
    /// ett av dem bara som arkiv (som när rådygnet raderats efter 14 dagar), nätterna räknas av appens egen laddning
    /// (`K18Nights.computeDue`), och `PaslagRakning.sidor` körs med standardläsarna `läsSekunder` och `läsNatt` och en
    /// tillfällig cachemapp. Dagens nyckel jämförs med Morgons (`MorningCardView.days`). En andra körning med cachen
    /// ska ge samma sidor. Bilden `vag-paslag-filer` ritas ur sidorna filerna gav.
    func test3PaslagFiler() throws {
        let fm = FileManager.default
        try NightFiles.prepareFolder()
        let finns: [String] = (try? fm.contentsOfDirectory(atPath: NightFiles.folder.path)) ?? []
        guard finns.isEmpty else {
            throw XCTSkip("appens mapp har redan \(finns.count) filer: provet går inte över någon annans nätter")
        }
        let cache: URL = fm.temporaryDirectory.appendingPathComponent("paslag-prov-" + UUID().uuidString, isDirectory: true)
        defer {
            let namn: [String] = (try? fm.contentsOfDirectory(atPath: NightFiles.folder.path)) ?? []
            for n in namn { try? fm.removeItem(at: NightFiles.folder.appendingPathComponent(n)) }
            try? fm.removeItem(at: cache)
        }

        let zon: Int = DemoNights.utcOffsetSeconds
        let nätter: [DemoK18Nights.Night] = DemoK18Nights.nights(count: 4, stages: true, movementBouts: true)
        let senaste: DemoK18Nights.Night = try XCTUnwrap(nätter.last)
        let dag0: WakeDay = WakeDay(Date(timeIntervalSince1970: Double(senaste.wake)), utcOffsetSeconds: zon)
        let nu: Date = NightLedger.windowEnd(dag0, utcOffsetSeconds: TimeZone.current.secondsFromGMT())
            .addingTimeInterval(3 * 3600)
        let nuS: Int = Int(nu.timeIntervalSince1970)
        XCTAssertEqual(PaslagRakning.lokalDag(nuS, { (_: Int) -> Int in zon }), dag0.daysSince1970,
                       "klockan står på uppvakningsdagen (i provets zon)")

        // Notiserna per dygnsfil: nätterna, och vakna dagar (tre sekunder per minut, kl 07.30–17.30) som ger minuter med
        // puls och rörelse. Dagarna är vakna (armen rör sig), så att natten inte förlängs av dem.
        var perStam: [String: [RawFrame]] = [:]
        for n in nätter {
            for x in DemoK18Frames.notifications(n.records) {
                perStam[DayLog.stem(for: x.time, utcOffsetSeconds: zon), default: []].append(x)
            }
        }
        var rnd: PaslagSlump = PaslagSlump(seed: 31)
        for k in 0..<8 {
            let d: Int = dag0.daysSince1970 - k
            let midnatt: Int = d * 86400 - zon
            var poster: [K18Record] = []
            for t in 450..<1050 {
                let minut: Int = midnatt + t * 60
                if minut + 3 > nuS { break }
                let rörelse: Double = 0.04 + abs(rnd.gauss(0, 0.05))
                let puls: Int = Int((62 + 60 * rörelse + rnd.gauss(0, 2)).rounded())
                for sek in 0..<3 {
                    let x: Double = sek % 2 == 0 ? rörelse / 2 : -rörelse / 2
                    poster.append(K18Record(time: minut + sek, pulse: puls, rr: [],
                                            gravity: K18Record.Gravity(x: x, y: 0, z: 1),
                                            skinTemperature: 33.0, bandTemperature: 31.0))
                }
            }
            for x in DemoK18Frames.notifications(poster) {
                perStam[DayLog.stem(for: x.time, utcOffsetSeconds: zon), default: []].append(x)
            }
        }

        // Dygnet som bara finns som arkiv: dag0 − 2. Inget rådygn skrivs för det.
        let arkivDag: Int = dag0.daysSince1970 - 2
        let arkivStam: String = DayLog.stem(for: Date(timeIntervalSince1970: Double(arkivDag * 86400 + 43200 - zon)),
                                            utcOffsetSeconds: zon)
        for (stam, notiser) in perStam {
            let sida: Data = RecordingLog.header(utcOffsetSeconds: zon)
            let ramar: Data = DemoK18Frames.log(notiser)
            if stam == arkivStam {
                let dagen: DayLog.Day = try XCTUnwrap(DayLog.day(ofStem: stam))
                let arkiv: DayArchive = DayArchive.build(day: dagen, sidecar: sida, frames: ramar)
                NightFiles.write(arkiv.encode(), to: NightFiles.archive(stam))
            } else {
                NightFiles.write(sida, to: NightFiles.pulse(stam))
                NightFiles.write(ramar, to: NightFiles.frames(stam))
            }
        }
        XCTAssertNotNil(perStam[arkivStam], "dygnet som ska vara arkiv har notiser")
        XCTAssertEqual(NightFiles.rawSize(arkivStam), 0, "inget rådygn för arkivdygnet")
        XCTAssertGreaterThan(NightFiles.archiveSize(arkivStam), 0, "arkivet är skrivet")

        // Appens laddning av nätterna, och Morgons val av dem.
        XCTAssertTrue(K18Nights.computeDue(now: nu), "något räknades och sparades")
        let k18: [NightSummary] = K18Nights.summaries()
        XCTAssertFalse(k18.isEmpty, "nätter ur bandet")

        // Körningen med standardläsarna och en tillfällig cache.
        var anmälningar: Int = 0
        let ut1: PaslagUtfall = PaslagRakning.sidor(
            summaries: k18, passen: [], now: nu, utcOffset: { (_: Int) -> Int in zon }, mapp: cache,
            tidszon: TimeZone(secondsFromGMT: zon) ?? TimeZone.current,
            framsteg: { (_: String, _: Int, _: Int) -> Void in anmälningar += 1 })
        print("PROV: stress filer: \(ut1.dygnMedMinuter) dygn med minuter av \(ut1.dygnTotalt), "
              + "\(ut1.nätterMedFönster) nätter med fönster av \(ut1.nätterBand), \(ut1.sidor.count) sidor, "
              + "\(anmälningar) anmälningar, orsak: \(ut1.orsak ?? "-")")
        XCTAssertGreaterThanOrEqual(ut1.dygnMedMinuter, 5, "dygnen med påhittade sekunder har minuter")
        XCTAssertGreaterThan(anmälningar, 0, "framsteg anmäls")
        XCTAssertFalse(ut1.avbruten)

        // Dagens nyckel är Morgons: kortets dag (`MorningCard.Day.day`) finns bland sidorna.
        let morgnar: [MorningCard.Day] = MorningCardView.days(summaries: k18)
        if let sista = morgnar.last {
            XCTAssertEqual(sista.day, dag0, "Morgons senaste dag är uppvakningsdagen")
        }
        let sida: PaslagSida = try XCTUnwrap(ut1.sidor[dag0], "stressens sida för den senaste natten ur filerna: \(ut1.orsak ?? "-")")
        XCTAssertTrue(sida.idag.punkter.count > 50, "kurvan har punkter")

        // Arkivdygnet har minuter i cachen.
        let arkivCache: PaslagDygnCache = try XCTUnwrap(
            PaslagFiler.läs(PaslagDygnCache.self, från: PaslagFiler.url(cache, "dygn-", arkivDag)),
            "cachen för dygnet som bara finns som arkiv")
        XCTAssertFalse(arkivCache.minut.isEmpty, "arkivdygnet gav minuter")

        // En andra körning med cachen ger samma sidor.
        let ut2: PaslagUtfall = PaslagRakning.sidor(
            summaries: k18, passen: [], now: nu, utcOffset: { (_: Int) -> Int in zon }, mapp: cache,
            tidszon: TimeZone(secondsFromGMT: zon) ?? TimeZone.current)
        XCTAssertEqual(ut2.sidor, ut1.sidor, "cachen ger samma sidor")
        XCTAssertEqual(ut2.dygnMedMinuter, ut1.dygnMedMinuter)

        // Bilden: sidorna filerna gav, på Morgons kort ur den vanliga provdatan (nyckeln är kortets dag).
        let demo = try IdunnProv.laddaDemo()
        let demoNätter: [Trends.IdunNight] = demo.summaries.compactMap(\.idunNight) + demo.history
        let demoDagar: [MorningCard.Day] = MorningCard.days(idun: Trends.idunValues(demoNätter))
        let kort: MorningCard.Day = try XCTUnwrap(demoDagar.last)
        let demoNatt: NightSummary = try XCTUnwrap(MorningCardView.nights(demo.summaries)[kort.day])
        try rendera(MorningCardStack(card: kort, summary: demoNatt, bundle: demo.bundles[kort.day])
                        .environment(\.paslag, [kort.day: sida]),
                    namn: "vag-paslag-filer")
    }

    // MARK: Ritverktygen (som IdunnProvH23)

    private func rendera(_ vy: some View, namn: String) throws {
        let innehåll = vy
            .frame(width: Self.bredd)
            .fixedSize(horizontal: false, vertical: true)
            .background(Tema.bg)
            .environment(\.colorScheme, .dark)
            .environment(\.locale, Locale(identifier: "sv_SE"))
        for skala in [3.0, 2.0, 1.0] as [CGFloat] {
            let r = ImageRenderer(content: innehåll)
            r.scale = skala
            r.proposedSize = ProposedViewSize(width: Self.bredd, height: nil)
            if let bild = r.uiImage, let png = bild.pngData() {
                try skriv(png, namn: namn, storlek: bild.size, skala: bild.scale)
                return
            }
            print("PROV: \(namn) gick inte att rita @\(Int(skala))x")
        }
        XCTFail("kunde inte rita \(namn)")
    }

    private func fånga(_ vy: some View, namn: String, höjd: CGFloat) throws {
        let vc = UIHostingController(rootView: vy
            .environment(\.colorScheme, .dark)
            .environment(\.locale, Locale(identifier: "sv_SE")))
        let scen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let fönster: UIWindow = scen.map { UIWindow(windowScene: $0) } ?? UIWindow()
        fönster.frame = CGRect(x: 0, y: 0, width: Self.bredd, height: höjd)
        fönster.overrideUserInterfaceStyle = .dark
        fönster.rootViewController = vc
        fönster.isHidden = false
        vc.view.frame = fönster.bounds
        vc.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        vc.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(3, 8_100 / höjd)
        let bild = UIGraphicsImageRenderer(bounds: fönster.bounds, format: format).image { _ in
            _ = fönster.drawHierarchy(in: fönster.bounds, afterScreenUpdates: true)
        }
        fönster.isHidden = true
        fönster.rootViewController = nil
        guard let png = bild.pngData() else {
            XCTFail("kunde inte fånga \(namn)")
            return
        }
        try skriv(png, namn: namn, storlek: bild.size, skala: bild.scale)
    }

    private func skriv(_ png: Data, namn: String, storlek: CGSize, skala: CGFloat) throws {
        let väg = "\(Self.ut)/\(namn).png"
        try png.write(to: URL(fileURLWithPath: väg))
        print("PROV: skrev \(väg) (\(Int(storlek.width * skala))×\(Int(storlek.height * skala)) px)")
    }
}
