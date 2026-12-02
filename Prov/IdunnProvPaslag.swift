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
import Night
import Paslag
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
}

/// Ett dygns sida (`PaslagSida`) ur påhittade dygn: 42 dygn före `dag` så att varje dygn av de 14 har 28 dygn bakom sig.
/// Var fjärde dygn har en bastu klockan 17 (ett pass), var femte en orolig kvällsstund utanför pass.
private func paslagSida(dag: Int) -> PaslagSida? {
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
        minuter.append(Paslag.Minute(minute: dag0 + t, pulse: puls + rnd.gauss(0, 2.5), movement: rörelse))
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
                                              slut: nolla + PaslagProvdag.bastu.upperBound, namn: "Bastu"))
            märken.append(PaslagDag.Passmärke(start: nolla + PaslagProvdag.promenad.lowerBound,
                                              slut: nolla + PaslagProvdag.promenad.upperBound, namn: "Promenad"))
        } else if d % 4 == 1 {
            märken.append(PaslagDag.Passmärke(start: nolla + 17 * 60, slut: nolla + 17 * 60 + 29, namn: "Bastu"))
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

        let sida: PaslagSida = try XCTUnwrap(paslagSida(dag: dag.daysSince1970), "påslagets sida för provdagen")
        XCTAssertEqual(sida.bakåt.count, 13, "13 dygn bakåt och dagen själv")
        XCTAssertTrue(sida.idag.punkter.count > 100, "kurvan har många punkter")
        XCTAssertEqual(sida.idag.minuterPerNivå.count, 3)
        XCTAssertTrue(sida.idag.tal.highInSessions > 0, "bastun syns som högt påslag i passet")
        XCTAssertNotNil(sida.idag.tal.sleepHigh, "morgonens natt finns")
        print("PROV: påslag \(sida.idag.punkter.count) punkter, högt utanför pass \(sida.idag.tal.highOutsideSessions) min, "
              + "i pass \(sida.idag.tal.highInSessions) min, ur påhittade dygn")

        try rendera(PaslagKort(dag: sida.idag).padding(.horizontal, 16).padding(.vertical, 8), namn: "paslag-kort")
        try rendera(MorningCardStack(card: kort, summary: senaste, bundle: paket)
                        .environment(\.paslag, [dag: sida]),
                    namn: "paslag-morgon")
        try fånga(NavigationStack { PaslagSkarm(sida: sida) }, namn: "paslag-sida", höjd: 1_500)
        try rendera(MorningCardStack(card: kort, summary: senaste, bundle: paket), namn: "paslag-morgon-utan")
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
