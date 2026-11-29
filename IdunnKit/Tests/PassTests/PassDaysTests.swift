import Foundation
import XCTest
@testable import Pass

// BESLUT B163 · METOD M88. Veckan som den är. Passen är påhittade (CLAUDE.md §Dataregeln).

final class PassDaysTests: XCTestCase {
    /// Måndagen 2030-01-07 är dag 21921.
    let måndag = 21921

    /// Ett pass på dagen `dag`, `minuter` långt, som startar `timme` UTC.
    func pass(_ dag: Int, minuter: Int, typ: PassKind? = .kondition, timme: Int = 12, stoppat: Bool = true,
              egen: String? = nil, steg: Double? = nil, spår: [TrackPoint]? = nil) -> Pass {
        let start = Date(timeIntervalSince1970: Double(dag) * 86_400 + Double(timme) * 3_600)
        return Pass(start: start, stop: stoppat ? start.addingTimeInterval(Double(minuter * 60)) : nil,
                    kind: egen == nil ? typ : nil, track: spår, stepHeightCm: steg, customKind: egen)
    }

    func dag(_ p: Pass) -> Int { Int(p.start.timeIntervalSince1970) / 86_400 }

    func testDagarnaHarAllaStoppadePassIDagensOrdning() {
        let alla = [pass(måndag + 2, minuter: 20, typ: .bastu, timme: 18),
                    pass(måndag + 2, minuter: 40, typ: .styrka, timme: 7),
                    pass(måndag + 6, minuter: 5, typ: .dusch),
                    pass(måndag + 3, minuter: 30, stoppat: false),          // pågår: inte med
                    pass(måndag + 7, minuter: 30),                          // nästa vecka
                    pass(måndag - 1, minuter: 30)]                          // veckan före
        let d = PassDays.days(alla, weekStart: måndag, dayOf: dag)
        XCTAssertEqual(d.count, 7)
        XCTAssertEqual(d[2].map(\.kind), [.styrka, .bastu])                 // tidigast först
        XCTAssertEqual(d[6].map(\.kind), [.dusch])                          // dusch är med, som bastun
        XCTAssertEqual(d[3], [])
        XCTAssertEqual(d.reduce(0) { $0 + $1.count }, 3)
    }

    func testTyperFlestFörstOchEgnaOrdOchSteptestFörSig() {
        let alla = [pass(måndag, minuter: 20, typ: .bastu), pass(måndag + 1, minuter: 25, typ: .bastu),
                    pass(måndag + 1, minuter: 60, typ: .styrka),
                    pass(måndag + 2, minuter: 90, egen: "Padel"),
                    pass(måndag + 3, minuter: 10, typ: nil, steg: 20),
                    pass(måndag + 4, minuter: 30, typ: .golf, stoppat: false),
                    pass(måndag + 8, minuter: 30, typ: .bastu)]
        let k = PassDays.kinds(alla, fromDay: måndag, dayOf: dag)
        XCTAssertEqual(k.map(\.name), ["Bastu", "Padel", "Styrka", "Steptest"])
        XCTAssertEqual(k[0].passes, 2)
        XCTAssertEqual(k[0].seconds, 45 * 60)
        XCTAssertEqual(k[0].kind, .bastu)
        XCTAssertTrue(k[1].isCustom)
        XCTAssertNil(k[1].kind)
        XCTAssertTrue(k[3].isStepTest)
        XCTAssertNil(k[3].kind)
    }

    func testSträckanSummerasPerTyp() {
        let start = Date(timeIntervalSince1970: Double(måndag) * 86_400 + 43_200)
        // Två punkter en tusendels grad isär i latitud: cirka 111 m.
        let spår = [TrackPoint(t: start, lat: 57.0, lon: 14.0, accuracy: 5),
                    TrackPoint(t: start.addingTimeInterval(60), lat: 57.001, lon: 14.0, accuracy: 5)]
        let alla = [pass(måndag, minuter: 30, typ: .promenad, spår: spår),
                    pass(måndag + 1, minuter: 30, typ: .promenad)]
        let k = PassDays.kinds(alla, fromDay: måndag, dayOf: dag)
        XCTAssertEqual(k.count, 1)
        XCTAssertEqual(k[0].passes, 2)
        XCTAssertEqual(k[0].meters, PassRoute.distance(spår), accuracy: 0.001)
        XCTAssertGreaterThan(k[0].meters, 100)
    }

    func testVeckornaSenastFörstUtanTommaVeckor() {
        let alla = [pass(måndag - 14, minuter: 30), pass(måndag + 1, minuter: 30, timme: 7),
                    pass(måndag + 1, minuter: 20, timme: 19), pass(måndag + 3, minuter: 30, stoppat: false)]
        let v = PassDays.weeks(alla, dayOf: dag)
        XCTAssertEqual(v.map(\.weekStart), [måndag, måndag - 14])           // veckan emellan är tom
        XCTAssertEqual(v[0].passes.count, 2)
        XCTAssertGreaterThan(v[0].passes[0].start, v[0].passes[1].start)    // senast först
        XCTAssertEqual(v[0].seconds, 50 * 60)
    }

    func testIngaPass() {
        XCTAssertEqual(PassDays.days([], weekStart: måndag, dayOf: dag), Array(repeating: [], count: 7))
        XCTAssertEqual(PassDays.kinds([], fromDay: måndag, dayOf: dag), [])
        XCTAssertEqual(PassDays.weeks([], dayOf: dag), [])
    }
}
