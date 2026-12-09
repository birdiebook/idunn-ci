import Foundation
import Combine
import Night
import Pass
import Paslag
import WhoopFrames

/// Påslagets läge, för raden på Data: vad räkningen gör just nu och hur den gick sist. Inga mätvärden, bara antal.
enum PaslagLäge: Equatable {
    /// Inga nätter ur bandet än: räkningen startar inte förrän de finns.
    case väntar
    /// Räkningen går: steget ("dygn" eller "nätter"), hur många som är klara och hur många det är.
    case räknar(steg: String, klart: Int, av: Int)
    /// Räkningen gav sidor: antal dygn med en sida, när den blev klar och hur många sekunder den tog.
    case klar(dygn: Int, när: Date, sekunder: Int)
    /// Räkningen gav inga sidor, med orsaken i klartext.
    case tomt(orsak: String)
    /// Appen gick i bakgrunden mitt i räkningen; det som hunnits ligger i cachen och räkningen tar upp tråden igen.
    case avbruten
}

/// BESLUT B174 · METOD M89
/// Påslagets väg från bandets historik och de sparade passen till kortet på Morgon (B173). Räkningen är IdunnKits
/// (`Paslag`, B172); här läses underlaget (minuterna ur dygnens filer, nätternas fönster ur `K18Nights.result`),
/// sparas i en liten cache och görs till `PaslagSida` per morgon. Allt körs utanför huvudtråden, en körning i taget,
/// i en `Task` som kan avbrytas (appen i bakgrunden) och som alltid nollställer `pågår` på vägen ut.
/// Cachen ligger i appens Application Support under `paslag/` och lämnar aldrig telefonen: den följer inte med
/// Exportera, inte till coachen och inte i utvecklingskopian, och det finns ingen nätverkskod här (dataregeln).
@MainActor
final class PaslagModell: ObservableObject {
    static let shared = PaslagModell()

    /// Påslagets sidor per morgon (uppvakningsdag). Morgon ritar kortet bara när dagen finns här (B65).
    @Published private(set) var sidor: [WakeDay: PaslagSida] = [:]
    /// Läget, synligt på Data.
    @Published private(set) var läge: PaslagLäge = .väntar

    /// En körning pågår; en ny begäran medan den går väntar (den senaste gäller) och körs en gång efteråt.
    private var pågår: Bool = false
    private var väntar: (summaries: [NightSummary], passen: [Pass])?
    private var körning: Task<Void, Never>?
    /// Varje körning har ett nummer, så att ett framsteg som hinner ikapp efter att körningen slutat inte ritas över läget.
    private var körId: Int = 0

    private init() {}

    /// Räknar om påslaget ur nätterna och de sparade passen. Anropas när nätterna ändras, när en hämtning från bandet
    /// är klar, när appen blir aktiv och vid start; ny historik ger alltså en ny kurva (som passen, B121).
    func räkna(summaries: [NightSummary], passen: [Pass], now: Date = Date()) {
        // Utan en natt ur bandet finns inget att räkna på (och läsningen av 43 dygn vore bortkastad): vänta på nätterna.
        let harBandnatt: Bool = summaries.contains { (s: NightSummary) -> Bool in s.origin == .k18 }
        if !harBandnatt {
            if !pågår { läge = .väntar }
            // BESLUT B198. Utan påslag letas förslagen här, eftersom de annars letas när påslaget räknats klart.
            PassController.shared.hittaFörslag()
            return
        }
        if pågår {
            väntar = (summaries: summaries, passen: passen)
            return
        }
        // BESLUT B152 · B174. Inte medan ett pass går: läsningen är tung, och passet behöver telefonen. Ett pass som
        // slutar ändrar de sparade passen, och då räknas påslaget om (ContentView).
        if PassController.shared.state.phase == .running { return }
        pågår = true
        körId += 1
        let id: Int = körId
        let start: Date = Date()
        läge = .räknar(steg: "dygn", klart: 0, av: 0)
        körning = Task.detached(priority: .utility) { [weak self] () -> Void in
            let utfall: PaslagUtfall = PaslagRakning.sidor(
                summaries: summaries, passen: passen, now: now,
                borttagna: PassForslag.läsLager().dismissed.map { (d: PassSuggestions.Dismissed) -> ClosedRange<Int> in
                    d.startMinute...max(d.startMinute, d.endMinute)
                },
                framsteg: { (steg: String, klart: Int, av: Int) -> Void in
                    Task { @MainActor () -> Void in self?.framsteg(id: id, steg: steg, klart: klart, av: av) }
                })
            let sekunder: Int = Int(Date().timeIntervalSince(start).rounded())
            await self?.klar(utfall, id: id, sekunder: sekunder)
        }
    }

    /// Appen går i bakgrunden: körningen avbryts vid nästa kontroll (det som räknats ligger i cachen) och `pågår`
    /// nollställs av `klar`. ContentView räknar om när appen blir aktiv.
    func avbryt() {
        körning?.cancel()
    }

    private func framsteg(id: Int, steg: String, klart: Int, av: Int) {
        guard pågår, id == körId else { return }
        läge = .räknar(steg: steg, klart: klart, av: av)
    }

    private func klar(_ u: PaslagUtfall, id: Int, sekunder: Int) {
        pågår = false
        körning = nil
        if u.avbruten {
            läge = .avbruten
        } else if u.sidor.isEmpty {
            // En körning som inte gav något tar inte bort det som redan visas.
            läge = .tomt(orsak: u.orsak ?? "okänd orsak")
        } else {
            if u.sidor != sidor { sidor = u.sidor }
            läge = .klar(dygn: u.sidor.count, när: Date(), sekunder: sekunder)
            // BESLUT B195. Stress har just läst bandets historik och märkt knutens pass: förslagen på Pass letas ur
            // samma historik, så att ett pass som syns i Stress också föreslås.
            PassController.shared.hittaFörslag()
            PassController.shared.taEmotKnuten(u.knutPass)
        }
        if let nästa = väntar {
            väntar = nil
            räkna(summaries: nästa.summaries, passen: nästa.passen)
        }
    }
}

/// Vad en körning gav: sidorna, antalen den räknade och, när sidorna blev tomma, orsaken i klartext. Bara antal.
struct PaslagUtfall {
    var sidor: [WakeDay: PaslagSida] = [:]
    /// Dygn bland de 43 med minuter (ur cachen eller läsningen).
    var dygnMedMinuter: Int = 0
    var dygnTotalt: Int = 0
    /// Nätter ur bandet (en per uppvakningsdag, som Morgon väljer dem) inom de 43 dygnen, och hur många som fick fönster.
    var nätterBand: Int = 0
    var nätterMedFönster: Int = 0
    /// Nätter ur bandet i alla sammanfattningarna, också äldre än 43 dygn.
    var bandnätterAlla: Int = 0
    /// Körningen avbröts (appen i bakgrunden); sidorna är då inte kompletta och används inte.
    var avbruten: Bool = false
    var orsak: String?
    /// BESLUT B195. Knutens pass (Unix-minuter och typ) som Stress ritar, för förslagen på Pass.
    var knutPass: [PassDetection.Candidate] = []
}

// MARK: Cachefilerna

/// Ett pass ur knuten K3 i cachen: första och sista minuten (Unix-minuter) och typen (`PassKind.rawValue`).
struct PaslagMärkeCache: Codable, Equatable {
    var start: Int
    var slut: Int
    var typ: String?
}

/// Ett färdigt dygn: minuterna (tre parallella listor: Unix-minut, puls, rörelse) och knutens pass. `byggd` är
/// Unix-sekunden då det räknades; ett dygn som räknades före dygnet efter det tog slut räknas om (historik kan ha
/// kommit in sedan).
struct PaslagDygnCache: Codable, Equatable {
    var byggd: Int
    var minut: [Int]
    var puls: [Double?]
    var rörelse: [Double?]
    var pass: [PaslagMärkeCache]
}

/// Ett 5-minutersfönster av en natt i cachen (en spegel av `Paslag.Window`).
struct PaslagFönsterCache: Codable, Equatable {
    var start: Int
    var puls: Double?
    var lnR: Double?
    var stadium: Int?
    var vaken: Double
    var halva: Int
}

/// En natt i cachen: sömnperioden (Unix-sekunder) och fönstren. `nyckel` är vad nattens sammanfattning såg ut som när
/// den räknades (bygge och period); ändras den, räknas natten om.
struct PaslagNattCache: Codable, Equatable {
    var nyckel: String = ""
    var on: Int
    var off: Int
    var fönster: [PaslagFönsterCache]
}

/// Ett pass i kurvan: sparat eller ur knuten. Minuterna är Unix-minuter, sista minuten med.
struct PaslagMärke: Equatable {
    var start: Int
    var slut: Int
    var namn: String
    var symbol: String
    /// BESLUT B197. Knutens pass som inte är sparat: ett förslag.
    var förslag: Bool = false
}

enum PaslagFiler {
    static var standardMapp: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("paslag", isDirectory: true)
    }

    /// `paslag/dygn-2026-12-02.json` eller `paslag/natt-2026-12-02.json`.
    static func url(_ mapp: URL, _ förled: String, _ dag: Int) -> URL {
        mapp.appendingPathComponent(förled + DayLog.Day(daysSince1970: dag).text + ".json")
    }

    /// En fil som saknas eller inte går att läsa är ingen cache.
    static func läs<T: Decodable>(_ typ: T.Type, från url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(typ, from: data)
    }

    static func skriv<T: Encodable>(_ värde: T, till url: URL) {
        guard let data = try? JSONEncoder().encode(värde) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        NightFiles.write(data, to: url)
    }

    /// Filer som inte skrivits på 50 dygn tas bort.
    static func städa(_ mapp: URL, now: Date) {
        let gräns: Date = now.addingTimeInterval(-50 * 86400)
        let namn: [String] = (try? FileManager.default.contentsOfDirectory(atPath: mapp.path)) ?? []
        for n in namn where n.hasSuffix(".json") {
            let url: URL = mapp.appendingPathComponent(n)
            let v: URLResourceValues? = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            if let d = v?.contentModificationDate, d < gräns {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

// MARK: Räkningen

/// Kärnan: en ren funktion av nätter, pass och två läsare, utan huvudtråd och utan tillstånd. Provet (`vag-paslag`)
/// anropar den synkront med påhittade sekunder och nätter, med `mapp: nil` (ingen cache).
enum PaslagRakning {
    /// Så många färdiga dygn före i dag läses som minuter (historiken för dagen och gårdagen, M89: 28 dygn).
    static let historikDygn: Int = 42
    /// Så många dygn före i dag (och i dag) får en sida; varje sida har högst 13 dygn bakåt.
    static let sidoDygn: Int = 14
    static let bakåtDygn: Int = 13
    /// Ett pass som aldrig stoppats gäller högst så här länge.
    static let längstPass: Double = 12 * 3600

    /// Läser bandets sekunder för `[från, till)` ur dygnens filer (som `PassForslag.sekunder`, men för ett valfritt
    /// intervall). Blockerar: körs aldrig på huvudtråden.
    static func läsSekunder(_ från: Date, _ till: Date) -> [PassSuggestions.Second] {
        guard till > från else { return [] }
        let zon: Int = TimeZone.current.secondsFromGMT(for: från)
        var samlare: K18Collector = K18Collector(from: från, to: till)
        for stam in DayLog.stems(touching: från, to: till.addingTimeInterval(1), utcOffsetSeconds: zon) {
            guard NightFiles.size(stam) > 0, let fil = K18Nights.load(stam) else { continue }
            if let ramar = fil.frames {
                samlare.read(log: ramar)
            } else if let data = fil.archive, let arkiv = try? DayArchive.decode(data) {
                samlare.read(archive: arkiv)
            }
        }
        let poster: [K18Record] = samlare.series().records
        return poster.map { (r: K18Record) -> PassSuggestions.Second in
            PassSuggestions.Second(time: r.time, pulse: r.pulse, x: r.gravity.x, y: r.gravity.y, z: r.gravity.z,
                                   skinTemperature: r.skinTemperature)
        }
    }

    /// Nattens fönster ur dygnsfilerna (`K18Nights.result`, samma uträkning som Natten). `nil` för en natt som inte är
    /// ur bandets historik och för en natt utan resultat.
    static func läsNatt(_ s: NightSummary, _ nu: Date) -> PaslagNattCache? {
        guard s.origin == .k18, let r = K18Nights.result(for: s, now: nu) else { return nil }
        return nattUr(result: r)
    }

    /// Sömnperioden, de behållna slagen, skillnaderna och stadieepokerna ur ett resultat, som fönster (`Paslag.windows`).
    /// `nil` utan sömnperiod. Provet anropar den med en natt ur `DemoK18Nights`.
    static func nattUr(result r: NightResult) -> PaslagNattCache? {
        guard let sleep = r.sleep, sleep.wake > sleep.onset else { return nil }
        let on: Int = sleep.onset
        let off: Int = sleep.wake
        let kepta: [Beat] = r.beats.filter { (b: Beat) -> Bool in b.isKept }
        let slag: [(time: Double, rr: Double)] = kepta.map { (b: Beat) -> (time: Double, rr: Double) in
            (time: b.time, rr: b.rrMilliseconds)
        }
        let skillnader: [(time: Double, ms: Double)] = RRCleaning.differences(r.beats)
            .map { (d: RRCleaning.Difference) -> (time: Double, ms: Double) in (time: d.time, ms: d.milliseconds) }
        let epokS: Int = NightStages.epochSeconds
        var epoker: [Int]?
        if let st = r.stages {
            var e: [Int] = [Int](repeating: -1, count: max(0, (off - on + epokS - 1) / epokS))
            for x in st.epochs {
                guard let s = x.stage else { continue }
                let i: Int = Int((Double(x.start - on) / Double(epokS)).rounded())
                if i >= 0 && i < e.count { e[i] = s.rawValue }
            }
            epoker = e
        }
        let fönster: [Paslag.Window] = Paslag.windows(diffs: skillnader, beats: slag, on: on, off: off,
                                                      epochs: epoker, epochS: epokS)
        let spegel: [PaslagFönsterCache] = fönster.map { (w: Paslag.Window) -> PaslagFönsterCache in
            PaslagFönsterCache(start: w.start, puls: w.pulse, lnR: w.lnR, stadium: w.stage, vaken: w.awake, halva: w.half)
        }
        return PaslagNattCache(on: on, off: off, fönster: spegel)
    }

    // MARK: Hjälpare

    static func golv(_ a: Int, _ b: Int) -> Int {
        let q: Int = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    static func lokalZon(_ t: Int) -> Int {
        TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(t)))
    }

    /// Lokalt dagnummer (dagar sedan 1970-01-01) för Unix-sekunden `t`.
    static func lokalDag(_ t: Int, _ zon: (Int) -> Int) -> Int {
        golv(t + zon(t), 86400)
    }

    /// Unix-sekunden då lokala dagen `dag` börjar.
    static func lokalStart(_ dag: Int, _ zon: (Int) -> Int) -> Int {
        let gissning: Int = dag * 86400 - zon(dag * 86400)
        return dag * 86400 - zon(gissning)
    }

    private static func nyckel(_ s: NightSummary) -> String {
        let a: Int = Int(s.start?.timeIntervalSince1970 ?? 0)
        let b: Int = Int(s.end?.timeIntervalSince1970 ?? 0)
        return s.build + "|" + String(a) + "|" + String(b)
    }

    /// Så många sammanhängande dygn läses i ett svep (varje dygnsfil läses då högst en gång per svep och inte en gång
    /// per granne; läsaren tar dessutom med ett dygn på var sida). Tre dygn är ungefär 16 MB sekunder i minnet.
    static let dygnPerSvep: Int = 3

    /// Dygnets cache om dygnet är färdigt, annars `nil`. Färdigt är det när cachen räknades minst ett dygn efter dygnets
    /// slut, eller (BESLUT B198) när den räknades efter slutet och bandets minuter når fram till slutet: bandet lämnar sin
    /// historik i tidsordning, så när minuterna efter midnatt har hämtats kommer inget mer till det dygnet. Då läses
    /// gårdagen inte om vid varje räkning, och bara dagen som pågår läses.
    static func färdigCache(dag: Int, slut: Int, mapp: URL?) -> PaslagDygnCache? {
        guard let g = gammalCache(dag: dag, mapp: mapp) else { return nil }
        return ärFärdig(g, slut: slut) ? g : nil
    }

    /// BESLUT B198. Hur nära dygnets slut (sekunder) den sista minuten ska ligga för att dygnet ska räknas som helt.
    static let färdigMarginal: Int = 15 * 60

    /// BESLUT B198. Regeln ovan, ren, för testerna.
    static func ärFärdig(_ g: PaslagDygnCache, slut: Int) -> Bool {
        if g.byggd >= slut + 86400 { return true }
        guard g.byggd >= slut, let sista = g.minut.last else { return false }
        return sista * 60 >= slut - färdigMarginal
    }

    /// Dygnets cache hur gammal den än är (används när en ny läsning inte gav några sekunder).
    private static func gammalCache(dag: Int, mapp: URL?) -> PaslagDygnCache? {
        guard let m = mapp else { return nil }
        return PaslagFiler.läs(PaslagDygnCache.self, från: PaslagFiler.url(m, "dygn-", dag))
    }

    /// Minuterna och knutens pass ur ett dygns sekunder. Ett färdigt dygn sparas i cachen.
    private static func byggDygn(sekunder sek: [PassSuggestions.Second], dag: Int, färdigt: Bool, nu: Int, mapp: URL?,
                                 tidszon: TimeZone) -> PaslagDygnCache {
        let minuter: [PassDetection.Minute] = PassSuggestions.minutes(sek)
        let knut: [PassDetection.Candidate] = PassDetection.knotCandidates(minuter, steps: PassSuggestions.steps(sek),
                                                                            timeZone: tidszon)
        var c: PaslagDygnCache = PaslagDygnCache(byggd: nu, minut: [], puls: [], rörelse: [], pass: [])
        for m in minuter {
            c.minut.append(m.minute)
            c.puls.append(m.pulse)
            c.rörelse.append(m.movement)
        }
        c.pass = knut.map { (k: PassDetection.Candidate) -> PaslagMärkeCache in
            PaslagMärkeCache(start: k.startMinute, slut: k.endMinute, typ: k.kind?.rawValue)
        }
        if färdigt, let m = mapp { PaslagFiler.skriv(c, till: PaslagFiler.url(m, "dygn-", dag)) }
        return c
    }

    /// Anmäler framsteget högst ungefär två gånger i sekunden (och alltid första och sista).
    private static func anmäl(_ framsteg: (String, Int, Int) -> Void, senast: inout Date, steg: String, klart: Int,
                              av: Int) {
        let nu: Date = Date()
        if klart == 0 || klart >= av || nu.timeIntervalSince(senast) >= 0.4 {
            senast = nu
            framsteg(steg, klart, av)
        }
    }

    /// Nattens fönster ur cachen om sammanfattningen är densamma, annars räknade och sparade.
    private static func läsNattCache(_ s: NightSummary, dag: Int, nu: Date, mapp: URL?,
                             läsNatt: (NightSummary, Date) -> PaslagNattCache?) -> PaslagNattCache? {
        let nyckeln: String = nyckel(s)
        if let m = mapp,
           let c = PaslagFiler.läs(PaslagNattCache.self, från: PaslagFiler.url(m, "natt-", dag)),
           c.nyckel == nyckeln {
            return c
        }
        guard var ny = läsNatt(s, nu) else { return nil }
        ny.nyckel = nyckeln
        if let m = mapp { PaslagFiler.skriv(ny, till: PaslagFiler.url(m, "natt-", dag)) }
        return ny
    }

    // MARK: Kärnan

    /// En natt ur bandet med sin uppvakningsdag (dagnummer).
    private struct BandNatt {
        var dag: Int
        var natt: NightSummary
    }

    /// Orsaken i klartext när sidorna blev tomma, i den ordning som är mest upplysande.
    private static func tomOrsak(_ u: PaslagUtfall, nyasteNattDag: Int?, idag: Int) -> String {
        if u.bandnätterAlla == 0 { return "ingen natt ur bandet" }
        if u.dygnMedMinuter == 0 { return "inga dygnsfiler" }
        if u.nätterMedFönster == 0 { return "nätterna saknar sömnperiod eller slag" }
        guard let d = nyasteNattDag, d >= idag - sidoDygn else { return "ingen natt de senaste 14 dygnen" }
        return "för få dagar för baslinjen (behöver cirka två vakna dygn och en natt före)"
    }

    /// Påslagets sidor ur nätterna och de sparade passen (BESLUT B174). Parametrarna:
    /// - `summaries`: nätterna; en per uppvakningsdag inom de 42 dygnen före i dag och i dag räknas, de nyaste först
    ///   (samma val som Morgon: `NightSummary.preferred`, bara de ur bandet).
    /// - `passen`: de sparade passen (ett pass utan stopp gäller till `now`, högst 12 timmar).
    /// - `borttagna`: förslag användaren tagit bort med "Inte ett pass" (Unix-minuter, BESLUT B194): knutens pass där
    ///   märks inte som pass.
    /// - `now`: klockan. `utcOffset`: sekunder öster om Greenwich vid en Unix-sekund (telefonens zon).
    /// - `mapp`: cachens mapp, eller `nil` för ingen cache (provet).
    /// - `läsSekunder`: bandets sekunder för `[från, till)`, anropad en gång per svep om högst tre dygn.
    /// - `läsNatt`: en natts fönster ur dess sammanfattning.
    /// - `tidszon`: zonen knuten K3 räknar kalenderdygn i.
    /// - `framsteg`: steg, klara och antal, högst ett par gånger i sekunden.
    /// Dygn och nätter räknas från den nyaste bakåt och cachen skrivs per dygn och natt, så en körning som avbryts
    /// (`Task.isCancelled`) lämnar det nyaste klart och nästa körning fortsätter där den slutade.
    static func sidor(summaries: [NightSummary], passen: [Pass], now: Date = Date(),
                      borttagna: [ClosedRange<Int>] = [],
                      utcOffset: (Int) -> Int = PaslagRakning.lokalZon,
                      mapp: URL? = PaslagFiler.standardMapp,
                      läsSekunder: (Date, Date) -> [PassSuggestions.Second] = PaslagRakning.läsSekunder,
                      läsNatt: (NightSummary, Date) -> PaslagNattCache? = PaslagRakning.läsNatt,
                      tidszon: TimeZone = TimeZone.current,
                      framsteg: (String, Int, Int) -> Void = { (_: String, _: Int, _: Int) -> Void in }) -> PaslagUtfall {
        var u: PaslagUtfall = PaslagUtfall()
        var senastAnmäld: Date = Date.distantPast
        let nu: Int = Int(now.timeIntervalSince1970)
        let idag: Int = lokalDag(nu, utcOffset)
        let första: Int = idag - historikDygn

        // 1. Minuterna och knutens pass, dygn för dygn från det nyaste. Färdiga dygn ur cachen först, sedan det som
        // saknas i svep om några sammanhängande dygn (en läsning per svep).
        let dagar: [Int] = Array(första...idag).reversed()
        u.dygnTotalt = dagar.count
        var dygn: [Int: PaslagDygnCache] = [:]
        var behövs: [Int] = []
        for d in dagar {
            let färdigt: Bool = d < idag
            let slut: Int = färdigt ? lokalStart(d + 1, utcOffset) : nu
            if färdigt, let g = färdigCache(dag: d, slut: slut, mapp: mapp) {
                dygn[d] = g
            } else {
                behövs.append(d)
            }
        }
        var klart: Int = dygn.count
        anmäl(framsteg, senast: &senastAnmäld, steg: "dygn", klart: klart, av: dagar.count)
        var i: Int = 0
        while i < behövs.count {
            if Task.isCancelled {
                u.avbruten = true
                return u
            }
            var svep: [Int] = [behövs[i]]
            i += 1
            while i < behövs.count && svep.count < dygnPerSvep && behövs[i] == svep[svep.count - 1] - 1 {
                svep.append(behövs[i])
                i += 1
            }
            let nyast: Int = svep[0]
            let äldst: Int = svep[svep.count - 1]
            let från: Int = lokalStart(äldst, utcOffset)
            let till: Int = nyast < idag ? lokalStart(nyast + 1, utcOffset) : nu
            let sek: [PassSuggestions.Second] = till > från
                ? läsSekunder(Date(timeIntervalSince1970: TimeInterval(från)),
                              Date(timeIntervalSince1970: TimeInterval(till)))
                : []
            for d in svep {
                let färdigt: Bool = d < idag
                let a: Int = lokalStart(d, utcOffset)
                let b: Int = färdigt ? lokalStart(d + 1, utcOffset) : nu
                let del: [PassSuggestions.Second] = sek.filter { (s: PassSuggestions.Second) -> Bool in
                    s.time >= a && s.time < b
                }
                if del.isEmpty {
                    // Inga sekunder: en äldre cache för dygnet gäller hellre än ingenting.
                    if färdigt, let g = gammalCache(dag: d, mapp: mapp) { dygn[d] = g }
                } else {
                    dygn[d] = byggDygn(sekunder: del, dag: d, färdigt: färdigt, nu: nu, mapp: mapp, tidszon: tidszon)
                }
                klart += 1
            }
            anmäl(framsteg, senast: &senastAnmäld, steg: "dygn", klart: klart, av: dagar.count)
        }
        var perMinut: [Int: Paslag.Minute] = [:]
        var knutens: [PaslagMärke] = []
        for d in första...idag {
            guard let c = dygn[d] else { continue }
            let n: Int = min(c.minut.count, min(c.puls.count, c.rörelse.count))
            if n > 0 { u.dygnMedMinuter += 1 }
            for j in 0..<n {
                perMinut[c.minut[j]] = Paslag.Minute(minute: c.minut[j], pulse: c.puls[j], movement: c.rörelse[j])
            }
            for k in c.pass where k.slut >= k.start {
                let typ: PassKind? = k.typ.flatMap { (t: String) -> PassKind? in PassKind(rawValue: t) }
                // BESLUT B197. Ett förslag utan typ får frågetecknet, som på kortet Hittat i bandet.
                knutens.append(PaslagMärke(start: k.start, slut: k.slut, namn: typ?.displayName ?? "Pass",
                                           symbol: typ.map { (t: PassKind) -> String in PassFormat.symbol(t) } ?? "questionmark",
                                           förslag: true))
                u.knutPass.append(PassDetection.Candidate(startMinute: k.start, endMinute: k.slut, kind: typ,
                                                          elevatedMinutes: 0, meanReserve: 0))
            }
        }
        let minuter: [Paslag.Minute] = perMinut.values.sorted { (a: Paslag.Minute, b: Paslag.Minute) -> Bool in
            a.minute < b.minute
        }

        // 2. Nätterna: de som Morgon visar (en per uppvakningsdag, K18 före en gammal inspelning), de ur bandet, de
        // nyaste först. En dag räknas som sedd först när nattens fönster finns, så att en natt utan resultat inte
        // stänger dagen för en annan sammanfattning av den.
        var bandnätter: [BandNatt] = []
        for s in NightSummary.preferred(summaries) where s.origin == .k18 {
            if let wd = s.wakeDay { bandnätter.append(BandNatt(dag: wd.daysSince1970, natt: s)) }
        }
        u.bandnätterAlla = bandnätter.count
        bandnätter.sort { (a: BandNatt, b: BandNatt) -> Bool in a.dag > b.dag }
        let iSpannet: [BandNatt] = bandnätter.filter { (x: BandNatt) -> Bool in x.dag >= första && x.dag <= idag }
        u.nätterBand = iSpannet.count
        var nätter: [Paslag.Night] = []
        var sedda: Set<Int> = []
        var prövade: Int = 0
        anmäl(framsteg, senast: &senastAnmäld, steg: "nätter", klart: 0, av: iSpannet.count)
        for x in iSpannet {
            if Task.isCancelled {
                u.avbruten = true
                return u
            }
            prövade += 1
            if sedda.contains(x.dag) { continue }
            guard let c = läsNattCache(x.natt, dag: x.dag, nu: now, mapp: mapp, läsNatt: läsNatt) else {
                anmäl(framsteg, senast: &senastAnmäld, steg: "nätter", klart: prövade, av: iSpannet.count)
                continue
            }
            sedda.insert(x.dag)
            let fönster: [Paslag.Window] = c.fönster.map { (w: PaslagFönsterCache) -> Paslag.Window in
                Paslag.Window(start: w.start, pulse: w.puls, lnR: w.lnR, stage: w.stadium, awake: w.vaken, half: w.halva)
            }
            nätter.append(Paslag.Night(day: x.dag, on: c.on, off: c.off, windows: fönster))
            anmäl(framsteg, senast: &senastAnmäld, steg: "nätter", klart: prövade, av: iSpannet.count)
        }
        u.nätterMedFönster = nätter.count
        nätter.sort { (a: Paslag.Night, b: Paslag.Night) -> Bool in a.day < b.day }
        if Task.isCancelled {
            u.avbruten = true
            return u
        }

        // 3. Passen: de sparade gäller, och knutens pass som rör ett sparat tas bort.
        let fönsterStart: Int = golv(lokalStart(första, utcOffset), 60)
        var sparade: [PaslagMärke] = []
        for p in passen {
            let a: Double = p.start.timeIntervalSince1970
            let b: Double = p.stop.map { (d: Date) -> Double in d.timeIntervalSince1970 } ?? min(Double(nu), a + längstPass)
            let a0: Int = golv(Int(a), 60)
            let b0: Int = max(a0, golv(Int(b) - 1, 60))
            if b0 < fönsterStart { continue }
            sparade.append(PaslagMärke(start: a0, slut: b0, namn: p.kindName, symbol: PassFormat.symbol(p.kind)))
        }
        var märken: [PaslagMärke] = sparade
        for k in knutens {
            let rör: Bool = sparade.contains { (s: PaslagMärke) -> Bool in s.start <= k.slut && k.start <= s.slut }
            // BESLUT B194. Ett förslag som tagits bort är inget pass i Stress heller.
            let borta: Bool = borttagna.contains { (r: ClosedRange<Int>) -> Bool in
                r.lowerBound <= k.slut && k.start <= r.upperBound
            }
            if !rör, !borta { märken.append(k) }
        }
        märken.sort { (a: PaslagMärke, b: PaslagMärke) -> Bool in a.start < b.start }
        let sessioner: [Paslag.Session] = märken.map { (m: PaslagMärke) -> Paslag.Session in
            Paslag.Session(start: m.start, end: m.slut)
        }

        // 4. Kurvan.
        let dagarMedSida: Set<Int> = Set((idag - sidoDygn)...idag)
        let kurva: Paslag.Curve = Paslag.curve(minutes: minuter, nights: nätter, sessions: sessioner,
                                               utcOffset: utcOffset, rules: Paslag.Rules(), days: dagarMedSida)

        // 5. Sidorna: en dag per natt med uppvakning den dagen.
        var dygnen: [Int: PaslagDag] = [:]
        for d in (idag - sidoDygn)...idag {
            guard let natt = nätter.first(where: { (n: Paslag.Night) -> Bool in n.day == d }) else { continue }
            let start: Int = golv(natt.on, 60)
            let slut: Int = d == idag ? golv(nu, 60) : golv(lokalStart(d + 1, utcOffset), 60)
            let sömn: ClosedRange<Int> = start...max(start, golv(natt.off, 60))
            var inom: [PaslagDag.Passmärke] = []
            for m in märken where m.slut >= start && m.start <= slut {
                inom.append(PaslagDag.Passmärke(start: m.start, slut: m.slut, namn: m.namn, symbol: m.symbol,
                                                förslag: m.förslag))
            }
            let zon: Int = utcOffset(d == idag ? nu : natt.off)
            if let x = PaslagDag.ur(curve: kurva, dag: WakeDay(daysSince1970: d), start: start, slut: slut,
                                    sömn: [sömn], pass: inom, nätter: nätter, dagnummer: d, zon: zon) {
                dygnen[d] = x
            }
        }
        for (d, x) in dygnen {
            var bakåt: [PaslagDag] = []
            for e in (d - bakåtDygn)..<d {
                if let y = dygnen[e] { bakåt.append(y) }
            }
            u.sidor[WakeDay(daysSince1970: d)] = PaslagSida(idag: x, bakåt: bakåt)
        }
        if u.sidor.isEmpty {
            u.orsak = tomOrsak(u, nyasteNattDag: nätter.last?.day, idag: idag)
        }

        // 6. Städning.
        if let m = mapp { PaslagFiler.städa(m, now: now) }
        return u
    }
}
