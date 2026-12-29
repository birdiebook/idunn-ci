import Combine
import Foundation
import HeartRate
import Night
import UIKit
import WhoopFrames

/// BESLUT B200 · BESLUT B201 · METOD M90
/// Nuläget utan pass. Medan skärmen är öppen strömmar bandet pulsen och slagen (som i ett pass, `Recorder.startPulse`),
/// och puls och HRV visas live. En mätning (`starta`) räknar samma ström över två minuter och sparas. Historiken säger
/// efteråt om armen var stilla. Mätningarna ligger i `nulage.json` på telefonen och skickas inte till coachen
/// (dataregeln); livetalen sparas inte.
final class NulägeModell: ObservableObject {
    static let shared = NulägeModell()

    /// Alla mätningar, senast först. En som inte är klar väntar på bandets historik.
    @Published private(set) var mätningar: [SpotCheck] = []
    /// Mätningen som pågår.
    @Published private(set) var pågår: SpotCheck?
    @Published private(set) var nu = Date()
    /// Pulsen just nu, och HRV över den senaste minuten.
    @Published private(set) var puls: Int?
    @Published private(set) var hrv: Double?
    /// Ett pass äger pulsen: inget visas live här.
    @Published private(set) var passMäter = false

    /// Livepulsen sedan den startade, högst `sparadeSekunder`.
    private var live: [HeartRateSample] = []
    private var strömmar = false
    private var öppen = false
    private var pulsKom = Date.distantPast
    private var timer: Timer?
    private var fyllPågår = false
    private var fyllIgen = false
    /// Filen finns men gick inte att läsa: då skrivs den aldrig över.
    private var låst = false
    private let ioQueue = DispatchQueue(label: "se.birdiebook.idun.nulage", qos: .userInitiated)

    /// **antagande**. En livepuls äldre än så visas inte (som i passet).
    private static let tystEfter: TimeInterval = 10
    /// En hel mätning och lite till.
    private static let sparadeSekunder: TimeInterval = 180

    private static var fil: URL { NightFiles.folder.appendingPathComponent("nulage.json") }

    private init() {
        // Inte i provet (IdunnProv körs inuti appen): där ritas skärmen med påhittade värden.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.iBakgrunden() }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.iFörgrunden() }
        guard let data = try? Data(contentsOf: Self.fil) else { return }
        if let läst = try? JSONDecoder().decode([SpotCheck].self, from: data) {
            mätningar = läst.sorted { (a: SpotCheck, b: SpotCheck) -> Bool in a.start > b.start }
        } else {
            låst = true
        }
    }

    // MARK: Skärmen

    /// Skärmen Nuläge öppnas: strömmen på direkt.
    func öppna() {
        öppen = true
        börjaStrömma()
    }

    /// Skärmen stängs. En mätning som pågår går klart, annars stängs strömmen.
    func stäng() {
        öppen = false
        if pågår == nil { slutaStrömma() }
    }

    /// Appen syns inte: bandet strömmar bara vidare för en mätning.
    private func iBakgrunden() {
        if pågår == nil { slutaStrömma() }
    }

    private func iFörgrunden() {
        if pågår != nil { tick() }
        if öppen { börjaStrömma() }
    }

    // MARK: Mätningen

    /// En mätning. Har pulsen redan strömmat räknas den tiden som insvängning, så att mätningen blir kortare.
    func starta() {
        guard pågår == nil, strömmar else { return }
        let klockan = Date()
        let tidigast: Date = klockan.addingTimeInterval(-TimeInterval(SpotCheck.settleSeconds))
        let m = SpotCheck(start: max(tidigast, live.first?.time ?? klockan))
        nu = klockan
        pågår = m
        // Sparas direkt: dör appen under mätningen fylls den ändå ur bandets historik.
        mätningar.insert(m, at: 0)
        spara()
    }

    /// Avbryter mätningen och tar bort den.
    func avbryt() {
        guard let m = pågår else { return }
        avsluta()
        mätningar.removeAll { (x: SpotCheck) -> Bool in x.id == m.id }
        spara()
    }

    /// Ett pass startar och tar över pulsen: mätningen avbryts och strömmen lämnas.
    func lämnaTillPass() {
        avbryt()
        slutaStrömma()
        passMäter = öppen
    }

    func taBort(_ m: SpotCheck) {
        guard m.id != pågår?.id else { return }
        mätningar.removeAll { (x: SpotCheck) -> Bool in x.id == m.id }
        spara()
    }

    private func avsluta() {
        pågår = nil
        if !öppen || UIApplication.shared.applicationState == .background { slutaStrömma() }
    }

    // MARK: Strömmen

    private func börjaStrömma() {
        passMäter = PassController.shared.state.phase != .idle
        guard !strömmar, !passMäter else { return }
        strömmar = true
        live = []
        nu = Date()
        Recorder.shared.onPulse = { [weak self] (p: HeartRateMeasurement, tid: Date) -> Void in self?.taEmot(p, tid) }
        Recorder.shared.startPulse()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Skärmen släcks inte medan talen visas.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func slutaStrömma() {
        guard strömmar else { return }
        strömmar = false
        timer?.invalidate()
        timer = nil
        puls = nil
        hrv = nil
        live = []
        Recorder.shared.onPulse = nil
        Recorder.shared.stopPulse()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Ett prov i sekunden, på bandets egen sekund (telefonens när den saknas): radions fördröjning skakar annars
    /// tidsaxeln som rensningen letar utelämnade slag på.
    private func taEmot(_ p: HeartRateMeasurement, _ kom: Date) {
        let tid: Date = p.bandTime.map { (t: Int) -> Date in Date(timeIntervalSince1970: TimeInterval(t)) } ?? kom
        pulsKom = kom
        puls = p.bpm
        if live.last.map({ (s: HeartRateSample) -> Bool in s.time < tid }) ?? true {
            live.append(HeartRateSample(p, at: tid))
            live.removeAll { (s: HeartRateSample) -> Bool in tid.timeIntervalSince(s.time) > Self.sparadeSekunder }
            hrv = SpotCheck.liveRMSSD(live)
        }
        tick()
    }

    private func tick() {
        nu = Date()
        if nu.timeIntervalSince(pulsKom) > Self.tystEfter {
            if puls != nil { puls = nil }
            if hrv != nil { hrv = nil }
        }
        // Två sekunder till, så att de sista slagen hinner fram (METOD M48: median 1,3 s).
        guard let m = pågår, nu >= m.end.addingTimeInterval(2) else { return }
        let färdig: SpotCheck = m.measured(live: live)
        if let i = mätningar.firstIndex(where: { (x: SpotCheck) -> Bool in x.id == m.id }) { mätningar[i] = färdig }
        spara()
        avsluta()
    }

    // MARK: Bandets historik

    /// Fyller mätningarna som väntar ur dygnens filer. Anropas när en hämtning är slut, när nätterna lästs om och när
    /// appen öppnas. Läsningen görs på filkön.
    func fyll() {
        // BESLUT B152. Inte medan ett pass går.
        guard PassController.shared.state.phase != .running else { return }
        guard !fyllPågår else {
            fyllIgen = true
            return
        }
        let klockan = Date()
        let igång: UUID? = pågår?.id
        let väntar: [SpotCheck] = mätningar.filter { (m: SpotCheck) -> Bool in
            !m.isDone && m.id != igång && m.end < klockan
        }
        guard !väntar.isEmpty else { return }
        fyllPågår = true
        ioQueue.async { [weak self] in
            let fyllda: [SpotCheck] = väntar.map { (m: SpotCheck) -> SpotCheck in
                m.filled(from: PassHistorik.poster(från: m.start, till: m.end.addingTimeInterval(60), nådd: m.end,
                                                   sökTill: min(klockan, m.end.addingTimeInterval(SpotCheck.waitSeconds))),
                         now: klockan)
            }
            DispatchQueue.main.async { self?.fyllt(fyllda) }
        }
    }

    private func fyllt(_ fyllda: [SpotCheck]) {
        fyllPågår = false
        var lista: [SpotCheck] = mätningar
        for f in fyllda {
            if let i = lista.firstIndex(where: { (m: SpotCheck) -> Bool in m.id == f.id }) { lista[i] = f }
        }
        if lista != mätningar {
            mätningar = lista
            spara()
        }
        if fyllIgen {
            fyllIgen = false
            fyll()
        }
    }

    private func spara() {
        guard !låst else { return }
        let lista: [SpotCheck] = mätningar
        ioQueue.async {
            guard let data = try? JSONEncoder().encode(lista) else { return }
            try? NightFiles.prepareFolder()
            NightFiles.write(data, to: Self.fil)
        }
    }
}
