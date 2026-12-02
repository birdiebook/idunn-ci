import Foundation
import Combine
import Night
import Pass
import Paslag
import WhoopFrames

/// BESLUT B174 · METOD M89
/// Påslagets väg från bandets historik och de sparade passen till kortet på Morgon (B173). Räkningen är IdunnKits
/// (`Paslag`, B172); här läses underlaget (minuterna ur dygnens filer, nätternas fönster ur `K18Nights.result`),
/// sparas i en liten cache och görs till `PaslagSida` per morgon. Allt körs utanför huvudtråden, en körning i taget.
/// Cachen ligger i appens Application Support under `paslag/` och lämnar aldrig telefonen: den följer inte med
/// Exportera, inte till coachen och inte i utvecklingskopian, och det finns ingen nätverkskod här (dataregeln).
@MainActor
final class PaslagModell: ObservableObject {
    static let shared = PaslagModell()

    /// Påslagets sidor per morgon (uppvakningsdag). Morgon ritar kortet bara när dagen finns här (B65).
    @Published private(set) var sidor: [WakeDay: PaslagSida] = [:]

    /// En körning pågår; en ny begäran medan den går väntar (den senaste gäller) och körs en gång efteråt.
    private var pågår: Bool = false
    private var väntar: (summaries: [NightSummary], passen: [Pass])?

    private init() {}

    /// Räknar om påslaget ur nätterna och de sparade passen. Anropas när nätterna ändras, när en hämtning från bandet
    /// är klar och vid start; ny historik ger alltså en ny kurva (som passen, B121).
    func räkna(summaries: [NightSummary], passen: [Pass], now: Date = Date()) {
        // BESLUT B152 · B174. Inte medan ett pass går: läsningen är tung, och passet behöver telefonen. Ett pass som
        // slutar ändrar de sparade passen, och då räknas påslaget om (ContentView).
        if pågår || PassController.shared.state.phase == .running {
            väntar = pågår ? (summaries: summaries, passen: passen) : väntar
            return
        }
        pågår = true
        Task.detached(priority: .utility) { [weak self] () -> Void in
            let ny: [WakeDay: PaslagSida] = PaslagRakning.sidor(summaries: summaries, passen: passen, now: now)
            await self?.klar(ny)
        }
    }

    private func klar(_ ny: [WakeDay: PaslagSida]) {
        // En körning som inte gav något (filerna gick inte att läsa) tar inte bort det som redan visas.
        if !ny.isEmpty && ny != sidor { sidor = ny }
        pågår = false
        if let nästa = väntar {
            väntar = nil
            räkna(summaries: nästa.summaries, passen: nästa.passen)
        }
    }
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

    /// Minuterna och knutens pass för ett lokalt dygn `[start, slut)` (Unix-sekunder). Ett färdigt dygn läses ur
    /// cachen när den räknades minst ett dygn efter dygnets slut, annars räknas det om och sparas; ett dygn utan
    /// sekunder ger den gamla cachen, eller `nil`. I dag (`färdigt` falskt) cachas aldrig.
    private static func läsDygn(dag: Int, start: Int, slut: Int, färdigt: Bool, nu: Int, mapp: URL?,
                             tidszon: TimeZone,
                             läsSekunder: (Date, Date) -> [PassSuggestions.Second]) -> PaslagDygnCache? {
        var gammal: PaslagDygnCache?
        if färdigt, let m = mapp {
            gammal = PaslagFiler.läs(PaslagDygnCache.self, från: PaslagFiler.url(m, "dygn-", dag))
            if let g = gammal, g.byggd >= slut + 86400 { return g }
        }
        guard slut > start else { return gammal }
        let sek: [PassSuggestions.Second] = läsSekunder(Date(timeIntervalSince1970: TimeInterval(start)),
                                                        Date(timeIntervalSince1970: TimeInterval(slut)))
        if sek.isEmpty { return gammal }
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

    /// Påslagets sidor ur nätterna och de sparade passen (BESLUT B174). Parametrarna:
    /// - `summaries`: nätterna; en per uppvakningsdag inom de 42 dygnen före i dag och i dag räknas.
    /// - `passen`: de sparade passen (ett pass utan stopp gäller till `now`, högst 12 timmar).
    /// - `now`: klockan. `utcOffset`: sekunder öster om Greenwich vid en Unix-sekund (telefonens zon).
    /// - `mapp`: cachens mapp, eller `nil` för ingen cache (provet).
    /// - `läsSekunder`: bandets sekunder för `[från, till)`; provet matar påhittade sekunder.
    /// - `läsNatt`: en natts fönster ur dess sammanfattning; provet matar påhittade nätter.
    /// - `tidszon`: zonen knuten K3 räknar kalenderdygn i.
    static func sidor(summaries: [NightSummary], passen: [Pass], now: Date = Date(),
                      utcOffset: (Int) -> Int = PaslagRakning.lokalZon,
                      mapp: URL? = PaslagFiler.standardMapp,
                      läsSekunder: (Date, Date) -> [PassSuggestions.Second] = PaslagRakning.läsSekunder,
                      läsNatt: (NightSummary, Date) -> PaslagNattCache? = PaslagRakning.läsNatt,
                      tidszon: TimeZone = TimeZone.current) -> [WakeDay: PaslagSida] {
        let nu: Int = Int(now.timeIntervalSince1970)
        let idag: Int = lokalDag(nu, utcOffset)
        let första: Int = idag - historikDygn

        // 1. Minuterna och knutens pass.
        var perMinut: [Int: Paslag.Minute] = [:]
        var knutens: [PaslagMärke] = []
        for d in första...idag {
            let start: Int = lokalStart(d, utcOffset)
            let färdigt: Bool = d < idag
            let slut: Int = färdigt ? lokalStart(d + 1, utcOffset) : nu
            guard let c = läsDygn(dag: d, start: start, slut: slut, färdigt: färdigt, nu: nu, mapp: mapp,
                               tidszon: tidszon, läsSekunder: läsSekunder) else { continue }
            let n: Int = min(c.minut.count, min(c.puls.count, c.rörelse.count))
            for i in 0..<n {
                perMinut[c.minut[i]] = Paslag.Minute(minute: c.minut[i], pulse: c.puls[i], movement: c.rörelse[i])
            }
            for k in c.pass where k.slut >= k.start {
                let typ: PassKind? = k.typ.flatMap { (t: String) -> PassKind? in PassKind(rawValue: t) }
                knutens.append(PaslagMärke(start: k.start, slut: k.slut, namn: typ?.displayName ?? "Pass",
                                           symbol: PassFormat.symbol(typ)))
            }
        }
        let minuter: [Paslag.Minute] = perMinut.values.sorted { (a: Paslag.Minute, b: Paslag.Minute) -> Bool in
            a.minute < b.minute
        }

        // 2. Nätterna.
        var nätter: [Paslag.Night] = []
        var sedda: Set<Int> = []
        for s in summaries {
            guard let wd = s.wakeDay, wd.daysSince1970 >= första, wd.daysSince1970 <= idag,
                  !sedda.contains(wd.daysSince1970) else { continue }
            sedda.insert(wd.daysSince1970)
            guard let c = läsNattCache(s, dag: wd.daysSince1970, nu: now, mapp: mapp, läsNatt: läsNatt) else { continue }
            let fönster: [Paslag.Window] = c.fönster.map { (w: PaslagFönsterCache) -> Paslag.Window in
                Paslag.Window(start: w.start, pulse: w.puls, lnR: w.lnR, stage: w.stadium, awake: w.vaken, half: w.halva)
            }
            nätter.append(Paslag.Night(day: wd.daysSince1970, on: c.on, off: c.off, windows: fönster))
        }
        nätter.sort { (a: Paslag.Night, b: Paslag.Night) -> Bool in a.day < b.day }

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
            if !rör { märken.append(k) }
        }
        märken.sort { (a: PaslagMärke, b: PaslagMärke) -> Bool in a.start < b.start }
        let sessioner: [Paslag.Session] = märken.map { (m: PaslagMärke) -> Paslag.Session in
            Paslag.Session(start: m.start, end: m.slut)
        }

        // 4. Kurvan.
        let dagar: Set<Int> = Set((idag - sidoDygn)...idag)
        let kurva: Paslag.Curve = Paslag.curve(minutes: minuter, nights: nätter, sessions: sessioner,
                                               utcOffset: utcOffset, rules: Paslag.Rules(), days: dagar)

        // 5. Sidorna: en dag per natt med uppvakning den dagen.
        var dygnen: [Int: PaslagDag] = [:]
        for d in (idag - sidoDygn)...idag {
            guard let natt = nätter.first(where: { (n: Paslag.Night) -> Bool in n.day == d }) else { continue }
            let start: Int = golv(natt.on, 60)
            let slut: Int = d == idag ? golv(nu, 60) : golv(lokalStart(d + 1, utcOffset), 60)
            let sömn: ClosedRange<Int> = start...max(start, golv(natt.off, 60))
            var inom: [PaslagDag.Passmärke] = []
            for m in märken where m.slut >= start && m.start <= slut {
                inom.append(PaslagDag.Passmärke(start: m.start, slut: m.slut, namn: m.namn, symbol: m.symbol))
            }
            let zon: Int = utcOffset(d == idag ? nu : natt.off)
            if let x = PaslagDag.ur(curve: kurva, dag: WakeDay(daysSince1970: d), start: start, slut: slut,
                                    sömn: [sömn], pass: inom, nätter: nätter, dagnummer: d, zon: zon) {
                dygnen[d] = x
            }
        }
        var ut: [WakeDay: PaslagSida] = [:]
        for (d, x) in dygnen {
            var bakåt: [PaslagDag] = []
            for e in (d - bakåtDygn)..<d {
                if let y = dygnen[e] { bakåt.append(y) }
            }
            ut[WakeDay(daysSince1970: d)] = PaslagSida(idag: x, bakåt: bakåt)
        }

        // 6. Städning.
        if let m = mapp { PaslagFiler.städa(m, now: now) }
        return ut
    }
}
