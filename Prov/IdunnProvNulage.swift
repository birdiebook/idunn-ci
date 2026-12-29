// RITAR NULÄGET TILL PNG (BESLUT B200, METOD M90): skärmen innan pulsen kommit (`nulage-soker`), live före första
// mätningen (`nulage-live`), medan den mäter (`nulage-mater`) och med tidigare mätningar (`nulage-klar`), och kortet
// på Morgon (`nulage-kort`).
//
// DATAN ÄR PÅHITTAD. Riktig hälsodata får aldrig in här — CLAUDE.md §Dataregeln.

import XCTest
import SwiftUI
import UIKit
import Night
@testable import Idunn

@MainActor
final class IdunnProvNulage: XCTestCase {

    static let ut = "/tmp/idun_prov"
    static let bredd: CGFloat = 393

    private let nu = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(atPath: Self.ut, withIntermediateDirectories: true)
    }

    private func tidigare() -> [SpotCheck] {
        (1...9).map { (i: Int) -> SpotCheck in
            SpotCheck(start: nu.addingTimeInterval(-Double(i) * 86_400), isDone: true, pulse: 58 + Double(i % 3) * 2,
                      rmssd: 44 + Double(i % 4) * 4, moved: i == 4)
        }
    }

    func testNulaget() throws {
        let klar = SpotCheck(start: nu.addingTimeInterval(-300), isDone: true, pulse: 66, rmssd: 38)
        let mäter = SpotCheck(start: nu.addingTimeInterval(-70))
        let väntar = SpotCheck(start: nu.addingTimeInterval(-160))
        let stress = NulägeStress(värde: 1.3, klockslag: "08:55")
        try fånga(NavigationStack { NulägeSkärm(mätningar: [], väntan: "Söker pulsen från bandet") },
                  namn: "nulage-soker", höjd: 852)
        try fånga(NavigationStack { NulägeSkärm(mätningar: [], nu: nu, puls: 62, hrv: 47, stress: stress) },
                  namn: "nulage-live", höjd: 852)
        try fånga(NavigationStack {
            NulägeSkärm(mätningar: [mäter], pågår: mäter, nu: nu, puls: 62, hrv: 47, stress: stress)
        }, namn: "nulage-mater", höjd: 852)
        try fånga(NavigationStack {
            NulägeSkärm(mätningar: [klar] + tidigare(), nu: nu, puls: 64, hrv: 41, stress: stress)
        }, namn: "nulage-klar", höjd: 1_100)
        try fånga(VStack(spacing: 12) {
            NulägeKort(mätning: nil)
            NulägeKort(mätning: väntar)
            NulägeKort(mätning: klar)
        }.padding(16).background(Tema.bg), namn: "nulage-kort", höjd: 400)
    }

    // MARK: Ritverktyget

    /// Ett riktigt fönster: listor är UIKit och ritas inte av `ImageRenderer`.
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
        let väg = "\(Self.ut)/\(namn).png"
        try png.write(to: URL(fileURLWithPath: väg))
        print("PROV: skrev \(väg) (\(Int(bild.size.width * bild.scale))×\(Int(bild.size.height * bild.scale)) px)")
    }
}
