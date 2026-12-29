import XCTest
import HeartRate
import WhoopFrames
@testable import Night

/// METOD M90 · BESLUT B200. PÅHITTADE poster, en per sekund.
final class SpotCheckTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Puls 60 och växlande 980/1020 ms: varje skillnad är 40 ms, alltså RMSSD 40.
    private func poster(sekunder: Range<Int> = 0..<200, rörelse: Double = 0, rr: Bool = true,
                        pulsFöre: Int = 60) -> K18Series {
        K18Series(records: sekunder.map { (s: Int) -> K18Record in
            K18Record(time: 1_800_000_000 + s, pulse: s < SpotCheck.settleSeconds ? pulsFöre : 60,
                      rr: rr ? [s % 2 == 0 ? 980 : 1020] : [],
                      gravity: K18Record.Gravity(x: s % 2 == 0 ? 0 : rörelse, y: 0, z: 1),
                      skinTemperature: 33, bandTemperature: 31)
        })
    }

    func testPulsOchRmssdUtanInsvängningen() throws {
        let m = SpotCheck(start: start).filled(from: poster(pulsFöre: 110), now: start.addingTimeInterval(300))
        XCTAssertTrue(m.isDone)
        XCTAssertEqual(try XCTUnwrap(m.pulse), 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(m.rmssd), 40, accuracy: 0.001)
        XCTAssertFalse(m.moved)
    }

    func testVäntarTillsHistorikenNåttSlutet() {
        let m = SpotCheck(start: start)
        XCTAssertEqual(m.filled(from: poster(sekunder: 0..<140), now: start.addingTimeInterval(300)), m)
        XCTAssertEqual(m.filled(from: K18Series(records: []), now: start.addingTimeInterval(300)), m)
    }

    func testSlutarVäntaUtanTal() {
        let sent = start.addingTimeInterval(3 * 86_400)
        let m = SpotCheck(start: start).filled(from: K18Series(records: []), now: sent)
        XCTAssertTrue(m.isDone)
        XCTAssertNil(m.pulse)
        XCTAssertNil(m.rmssd)
    }

    /// BESLUT B201. Livepulsen: samma sekunder som posterna, som notiser.
    private func live(_ sekunder: Range<Int>) -> [HeartRateSample] {
        poster(sekunder: sekunder, pulsFöre: 110).records.map(K18Beats.sample)
    }

    func testLiveGerSammaTalSomHistorikenOchVäntarBaraPåRörelsen() throws {
        let m = SpotCheck(start: start)
        let l = m.measured(live: live(0..<150))
        let h = m.filled(from: poster(rörelse: 0.1, pulsFöre: 110), now: start.addingTimeInterval(300))
        XCTAssertFalse(l.isDone)
        XCTAssertEqual(l.pulse, h.pulse)
        XCTAssertEqual(try XCTUnwrap(l.rmssd), try XCTUnwrap(h.rmssd), accuracy: 0.001)
        XCTAssertTrue(l.filled(from: poster(rörelse: 0.1), now: start.addingTimeInterval(300)).moved)
        // Kommer historiken aldrig står livetalen kvar.
        let sent = l.filled(from: K18Series(records: []), now: start.addingTimeInterval(3 * 86_400))
        XCTAssertTrue(sent.isDone)
        XCTAssertEqual(sent.pulse, 60)
    }

    func testLiveHrvKommerNärSlagenRäcker() throws {
        XCTAssertNil(SpotCheck.liveRMSSD([]))
        XCTAssertNil(SpotCheck.liveRMSSD(live(0..<30)))
        XCTAssertEqual(try XCTUnwrap(SpotCheck.liveRMSSD(live(0..<32))), 40, accuracy: 0.001)
    }

    func testEttHålILivepulsenGerIngenSkillnadÖverHålet() throws {
        let hål = live(0..<150).filter { (s: HeartRateSample) -> Bool in
            !(80..<85).contains(Int(s.time.timeIntervalSince(start)))
        }
        XCTAssertEqual(try XCTUnwrap(SpotCheck(start: start).measured(live: hål).rmssd), 40, accuracy: 0.001)
    }

    func testUtanSlagIngenHrvMenPuls() {
        let m = SpotCheck(start: start).filled(from: poster(rr: false), now: start.addingTimeInterval(300))
        XCTAssertNil(m.rmssd)
        XCTAssertNotNil(m.pulse)
    }

    func testRörelseMärks() {
        let m = SpotCheck(start: start).filled(from: poster(rörelse: 0.1), now: start.addingTimeInterval(300))
        XCTAssertTrue(m.moved)
    }

    func testDetVanligaKräverSjuStillaMätningar() throws {
        let nu = SpotCheck(start: start, isDone: true, pulse: 70, rmssd: 30)
        func före(_ n: Int, moved: Bool = false) -> [SpotCheck] {
            (1...n).map { (i: Int) -> SpotCheck in
                SpotCheck(start: start.addingTimeInterval(-Double(i) * 86_400), isDone: true,
                          pulse: 60 + Double(i % 2) * 4, rmssd: 45 + Double(i % 2) * 10, moved: moved)
            }
        }
        XCTAssertNil(SpotCheck.usual(for: nu, in: före(6) + [nu]).pulse)
        XCTAssertNil(SpotCheck.usual(for: nu, in: före(8, moved: true)).pulse)
        let u = SpotCheck.usual(for: nu, in: före(8) + [nu])
        XCTAssertTrue(try XCTUnwrap(u.pulse).contains(62))
        XCTAssertFalse(try XCTUnwrap(u.pulse).contains(70))
        XCTAssertTrue(try XCTUnwrap(u.rmssd).contains(50))
        XCTAssertFalse(try XCTUnwrap(u.rmssd).contains(30))
    }

    func testGammalMätningRäknasInteIDetVanliga() {
        let nu = SpotCheck(start: start, isDone: true, pulse: 60, rmssd: 45)
        let gamla: [SpotCheck] = (0..<8).map { (i: Int) -> SpotCheck in
            SpotCheck(start: start.addingTimeInterval(-Double(29 + i) * 86_400), isDone: true, pulse: 60, rmssd: 45)
        }
        XCTAssertNil(SpotCheck.usual(for: nu, in: gamla).pulse)
    }
}
