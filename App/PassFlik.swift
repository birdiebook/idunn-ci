import SwiftUI
import Pass
import SleepNeed

/// BESLUT B133 · BESLUT B134
/// Fliken Pass i skissens form (design/skiss-pass-minimal.html, läget Mörkt, Full grå): de delade delarna
/// (zonernas grå trappa, remsan, ringen, pillren, ikonrutan, texterna), fliken i vila och veckans egen sida.
/// Ingen accentfärg: det man trycker på och det valda är `Tema.text` med `Tema.bg` som textfärg, allt annat grått.
/// Vyerna tar sin data som värden, så att provet ritar dem.

// MARK: - Zonerna som en grå trappa

/// BESLUT B133. Zonerna som en grå trappa från mörkt (zon 1) till ljust (zon 5), aldrig färger.
enum PassZonTrappa {
    static func color(_ zon: Int) -> Color {
        switch zon {
        // BESLUT B145 · BESLUT B137 · BESLUT B154. Zonerna har färg, och bara zonerna: grå, blå, grön, orangegul, röd,
        // dova (lägre mättnad) så att de passar det mörka; vila är mörk.
        case 1: return Color(rgb: 0x7F888E)
        case 2: return Color(rgb: 0x5281B4)
        case 3: return Color(rgb: 0x4E9C7A)
        case 4: return Color(rgb: 0xC39148)
        case 5: return Color(rgb: 0xB55A5E)
        default: return Color(rgb: 0x1F262A)
        }
    }
}

/// BESLUT B133. Tid per pulszon som en liggande remsa: en kapsel per zon med tid, bredd efter andelen.
struct ZonRemsa: View {
    let zoner: [PassZones.Share]
    var höjd: CGFloat = 6
    /// BESLUT B154. Den valda zonen; de andra tonas ner. nil = alla i full ton.
    var vald: Int? = nil

    private var delar: [PassZones.Share] {
        zoner.filter { (z: PassZones.Share) -> Bool in z.zone >= 1 && z.seconds > 0 }
    }

    var body: some View {
        GeometryReader { (g: GeometryProxy) in
            if delar.isEmpty {
                Capsule().fill(Tema.card2)
            } else {
                let summa: Double = max(1, delar.reduce(0) { (s: Double, z: PassZones.Share) -> Double in s + z.seconds })
                let rum: CGFloat = max(0, g.size.width - CGFloat(delar.count - 1) * 2)
                HStack(spacing: 2) {
                    ForEach(delar, id: \.zone) { (z: PassZones.Share) in
                        Capsule()
                            .fill(PassZonTrappa.color(z.zone))
                            .opacity(vald == nil || vald == z.zone ? 1 : 0.3)
                            .frame(width: max(3, rum * CGFloat(z.seconds / summa)))
                    }
                }
                .frame(width: g.size.width, alignment: .leading)
            }
        }
        .frame(height: höjd)
        .accessibilityHidden(true)
    }
}

/// BESLUT B133. En ring: spåret svagt, bågen i `Tema.text`, från klockan tolv.
struct PassRing: View {
    let andel: Double
    var storlek: CGFloat = 26
    /// BESLUT B137. Bågens färg: vit, eller zonens färg när ringen visar en zon.
    var färg: Color = Tema.text

    var body: some View {
        let a: Double = andel.isFinite ? min(1, max(0, andel)) : 0
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(a))
                .stroke(färg, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: storlek, height: storlek)
        .accessibilityHidden(true)
    }
}

/// BESLUT B133. Val som piller i en kapsel: det valda fyllt med `Tema.text`, övriga i `Tema.dim`.
struct PassPiller<T: Hashable>: View {
    let val: [(T, String)]
    let valt: T
    let välj: (T) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(val.enumerated()), id: \.offset) { (e: (offset: Int, element: (T, String))) in
                let värde: T = e.element.0
                let text: String = e.element.1
                let på: Bool = värde == valt
                Button { välj(värde) } label: {
                    Text(text)
                        .font(.system(size: 13, weight: på ? .semibold : .regular))
                        .foregroundStyle(på ? Tema.bg : Tema.dim)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 14)
                        .background(Capsule().fill(på ? Tema.text : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Tema.card))
    }
}

/// BESLUT B133. Ikonen för en passtyp i en ruta: ljus (vit med mörk ikon) eller grå.
struct PassIkonruta: View {
    let symbol: String
    var ljus: Bool = true

    var body: some View {
        Image(passSymbol: symbol)
            .font(.system(size: 16))
            .foregroundStyle(ljus ? Tema.bg : Tema.text)
            .frame(width: 36, height: 36)
            .background(RoundedRectangle(cornerRadius: 12).fill(ljus ? Tema.text : Tema.card2))
    }
}

// MARK: - Texterna

/// BESLUT B133 · BESLUT B134. Texterna i fliken och på veckans sida: rena funktioner.
enum PassFlikText {
    private static let månader: [String] = ["jan", "feb", "mar", "apr", "maj", "jun",
                                            "jul", "aug", "sep", "okt", "nov", "dec"]
    private static let dagar: [String] = ["Måndag", "Tisdag", "Onsdag", "Torsdag", "Fredag", "Lördag", "Söndag"]
    private static let dagarKort: [String] = ["må", "ti", "on", "to", "fr", "lö", "sö"]

    /// Veckodagens plats, 0 är måndag (1970-01-01 var en torsdag).
    private static func plats(_ dag: Int) -> Int { ((dag + 3) % 7 + 7) % 7 }

    private static func månad(_ dag: Int) -> String {
        let m: Int = PassPeriod.civil(day: dag).month
        return månader[max(0, min(11, m - 1))]
    }

    /// "vecka 47".
    static func vecka(_ dag: Int) -> String { "vecka \(PassPeriod.isoWeek(day: dag))" }

    /// BESLUT B135. Passets tid i statusraden: "24:10" under en timme, "1:05:09" från en timme.
    static func passtid(_ sekunder: TimeInterval) -> String {
        let s: Int = max(0, Int(sekunder.rounded(.down)))
        if s < 3_600 { return String(format: "%d:%02d", s / 60, s % 60) }
        return String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
    }

    /// Timmar:minuter, hela minuter: "1:40".
    static func timmar(_ sekunder: TimeInterval) -> String {
        let m: Int = max(0, Int((sekunder / 60).rounded()))
        return "\(m / 60):" + String(format: "%02d", m % 60)
    }

    /// BESLUT B163. Veckodagen kort: "må", "ti" …
    static func veckodagKort(_ dag: Int) -> String { dagarKort[plats(dag)] }

    /// BESLUT B163. Rubriken för en vecka i Alla pass: "Den här veckan", "Förra veckan", annars "Vecka 46".
    static func veckorubrik(_ måndag: Int, idag: Int) -> String {
        let denna: Int = PassWeek.weekStart(day: idag)
        if måndag == denna { return "Den här veckan" }
        if måndag == denna - 7 { return "Förra veckan" }
        return "Vecka \(PassPeriod.isoWeek(day: måndag))"
    }

    /// "Idag", "Igår", veckodagen under en vecka, annars "12 nov".
    static func veckodag(_ dag: Int, idag: Int) -> String {
        let skillnad: Int = idag - dag
        if skillnad == 0 { return "Idag" }
        if skillnad == 1 { return "Igår" }
        if skillnad >= 2 && skillnad <= 6 { return dagar[plats(dag)] }
        return "\(PassPeriod.civil(day: dag).day) \(månad(dag))"
    }

    /// Texten under en stapel: veckodag (V), veckonummer (M) eller månad (6M, Å).
    static func stapel(_ b: PassPeriod.Bucket, period: PassPeriod) -> String {
        switch period {
        case .week: return dagarKort[plats(b.startDay)]
        case .month: return "v \(PassPeriod.isoWeek(day: b.startDay))"
        case .halfYear, .year: return månad(b.startDay)
        }
    }

    static func rubrik(_ ö: PassPeriod.Overview) -> String {
        switch ö.period {
        case .week: return "Den här veckan"
        case .month: return "Fyra veckor"
        case .halfYear: return "Sex månader"
        case .year: return "Tolv månader"
        }
    }

    /// BESLUT B163. Bara antalet: inget snitt.
    static func underrad(_ ö: PassPeriod.Overview) -> String { "\(ö.passes) pass" }
}

// MARK: - Fliken i vila

/// BESLUT B133. Huvudet: "Pass" och veckan till vänster, kartan och steptestet som runda knappar till höger.
struct PassHuvud: View {
    let idag: Int
    let ute: () -> Void
    let steptest: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Pass").font(.system(size: 28, weight: .semibold)).foregroundStyle(Tema.text)
                Text(PassFlikText.vecka(idag)).font(.system(size: 28, weight: .semibold)).foregroundStyle(Tema.dim)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button(action: ute) {
                    Image(systemName: "map")
                        .font(.system(size: 16))
                        .foregroundStyle(Tema.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Tema.card))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Starta pass ute")
                Button(action: steptest) {
                    Image(systemName: "figure.stairs")
                        .font(.system(size: 16))
                        .foregroundStyle(Tema.bg)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Tema.text))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Starta steptest")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// BESLUT B158. Knappen under huvudet i vila: öppnar bladet för ett pass som läggs till för hand i efterhand.
struct PassManuellKnapp: View {
    let öppna: () -> Void

    var body: some View {
        Button(action: öppna) {
            Label("Lägg till i efterhand", systemImage: "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Tema.text)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Capsule().fill(Tema.card))
        }
        .buttonStyle(.plain)
    }
}

/// BESLUT B163 · METOD M88. Veckan som den är, utan jämförelse: en remsa måndag till söndag med en ikon per pass, och
/// tid och antal per typ. Ett tryck på en dag väljer den (passen visas under kortet); pilen öppnar Träningen.
struct VeckaKort: View {
    let dagar: [[Pass]]
    let typer: [PassDays.KindTotal]
    /// Veckans måndag och dagen i dag, dagar sedan 1970-01-01.
    let måndag: Int
    let idag: Int
    let vald: Int?
    let välj: (Int) -> Void
    let öppna: () -> Void

    /// Så många ikoner en dag visar; fler blir "+n".
    private static let ikonerPerDag = 3

    var body: some View {
        let antal: Int = dagar.reduce(0) { (s: Int, d: [Pass]) -> Int in s + d.count }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Den här veckan").font(.headline).foregroundStyle(Tema.text)
                Text("\(antal) pass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Tema.dim)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 9)
                    .background(Capsule().fill(Tema.card2))
                Spacer(minLength: 0)
                Button(action: öppna) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Tema.text)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().stroke(Color.white.opacity(0.06), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Öppna träningen")
            }
            remsa
            if typer.isEmpty {
                Text("Inga pass än den här veckan.")
                    .font(.footnote)
                    .foregroundStyle(Tema.dim)
            } else {
                VStack(spacing: 10) {
                    ForEach(typer, id: \.name) { (t: PassDays.KindTotal) in typrad(t) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tema.card, in: RoundedRectangle(cornerRadius: 24))
    }

    private var remsa: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(0..<7, id: \.self) { (i: Int) in
                let dag: Int = måndag + i
                let passen: [Pass] = i < dagar.count ? dagar[i] : []
                let framtid: Bool = dag > idag
                let på: Bool = vald == dag && !passen.isEmpty
                Button { välj(dag) } label: {
                    VStack(spacing: 6) {
                        Text(PassFlikText.veckodagKort(dag))
                            .font(.system(size: 11, weight: dag == idag ? .semibold : .regular))
                            .foregroundStyle(dag == idag ? Tema.text : Tema.dim)
                        VStack(spacing: 4) {
                            if passen.isEmpty {
                                Circle()
                                    .fill(framtid ? Color.clear : Tema.faint)
                                    .frame(width: 4, height: 4)
                                    .frame(height: 26)
                            } else {
                                ForEach(Array(passen.prefix(Self.ikonerPerDag).enumerated()), id: \.offset) {
                                    (e: (offset: Int, element: Pass)) in
                                    Image(passSymbol: VeckaKort.symbol(e.element))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Tema.bg)
                                        .frame(width: 26, height: 26)
                                        .background(Circle().fill(Tema.text))
                                }
                                if passen.count > Self.ikonerPerDag {
                                    Text("+\(passen.count - Self.ikonerPerDag)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Tema.dim)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .top)
                    .background(RoundedRectangle(cornerRadius: 14).fill(på ? Tema.card2 : Color.clear))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(passen.isEmpty)
                .accessibilityLabel(PassFlikText.veckodag(dag, idag: idag) + ", \(passen.count) pass")
            }
        }
    }

    private func typrad(_ t: PassDays.KindTotal) -> some View {
        var höger: String = "\(t.passes) pass · " + PassFormat.short(t.seconds)
        if t.meters >= 100 { höger += " · " + PassRuttFormat.km(t.meters) }
        return HStack(spacing: 10) {
            Image(passSymbol: VeckaKort.symbol(t))
                .font(.system(size: 13))
                .foregroundStyle(Tema.text)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 10).fill(Tema.card2))
            Text(t.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Tema.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(höger)
                .font(Font.system(size: 13).monospacedDigit())
                .foregroundStyle(Tema.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    /// Ikonen för ett pass: steptestet har sin egen.
    static func symbol(_ p: Pass) -> String { p.isStepTest ? "figure.stairs" : PassFormat.symbol(p) }

    static func symbol(_ t: PassDays.KindTotal) -> String {
        if t.isStepTest { return "figure.stairs" }
        if t.isCustom { return "tag" }
        return PassFormat.symbol(t.kind)
    }

    /// Dagen som väljs när ingen valts: i dag om den har pass, annars den senaste dagen i veckan med pass; `nil` utan pass.
    static func förvald(_ dagar: [[Pass]], måndag: Int, idag: Int) -> Int? {
        for i in stride(from: min(6, idag - måndag), through: 0, by: -1) where i < dagar.count && !dagar[i].isEmpty {
            return måndag + i
        }
        return nil
    }
}

/// BESLUT B163. Knappen under veckan: öppnar alla pass, vecka för vecka.
struct AllaPassKnapp: View {
    let antal: Int
    let öppna: () -> Void

    var body: some View {
        Button(action: öppna) {
            HStack {
                Text("Alla pass").font(.system(size: 14, weight: .medium)).foregroundStyle(Tema.text)
                Spacer(minLength: 8)
                Text("\(antal)").font(Font.system(size: 13).monospacedDigit()).foregroundStyle(Tema.dim)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Tema.dim)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Capsule().fill(Tema.card))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// BESLUT B133 · BESLUT B121. Ett hittat pass som ett kort med streckad kant: titel, tid och längd, Lägg till och Inte ett pass.
struct PassForslagKort: View {
    let förslag: [PassDetection.Candidate]
    let nu: Date
    let läggTill: (PassDetection.Candidate) -> Void
    /// BESLUT B150. Raden öppnar bladet där typen, egna ord, anteckningen och tiderna väljs.
    var öppna: (PassDetection.Candidate) -> Void = { _ in }
    let inteEtt: (PassDetection.Candidate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Hittat i bandet").font(.headline).foregroundStyle(Tema.text)
                Spacer(minLength: 0)
                Text("\(förslag.count) förslag")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Tema.dim)
            }
            ForEach(förslag, id: \.startMinute) { (f: PassDetection.Candidate) in
                VStack(alignment: .leading, spacing: 10) {
                    Button { öppna(f) } label: {
                        HStack(spacing: 12) {
                            PassIkonruta(symbol: f.kind.map { (k: PassKind) -> String in PassFormat.symbol(k) } ?? "questionmark")
                            VStack(alignment: .leading, spacing: 2) {
                                Text((f.kind?.displayName ?? "Pass") + "?")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Tema.text)
                                Text(PassForslagText.tid(f, nu: nu))
                                    .font(.system(size: 12))
                                    .foregroundStyle(Tema.dim)
                            }
                            Spacer(minLength: 8)
                            Text("\(f.minutes) min")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Tema.text)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Tema.dim)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 8) {
                        Button { läggTill(f) } label: {
                            Text("Lägg till")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Tema.bg)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(Capsule().fill(Tema.text))
                        }
                        .buttonStyle(.plain)
                        Button { inteEtt(f) } label: {
                            Text("Inte ett pass")
                                .font(.system(size: 14))
                                .foregroundStyle(Tema.text)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Tema.dim, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        )
    }
}

/// BESLUT B133. Bladet "Vad ska du göra?": Ute, Inne eller Steptest, och Starta.
struct StartBlad: View {
    enum Val { case ute, inne, steptest }

    let starta: (StartBlad.Val) -> Void
    @State private var val: Val = .inne

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Vad ska du göra?").font(.system(size: 22, weight: .semibold)).foregroundStyle(Tema.text)
            HStack(spacing: 8) {
                ruta(.ute, "figure.run", "Ute", "med karta")
                ruta(.inne, "dumbbell", "Inne", nil)
                ruta(.steptest, "figure.stairs", "Steptest", "10 min")
            }
            Text("Typen väljs när passet sparas, som i dag. Här väljs bara om kartan ska med.")
                .font(.footnote)
                .foregroundStyle(Tema.dim)
            Button { starta(val) } label: {
                Text("Starta")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Tema.bg)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Tema.text))
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .presentationDetents([.medium])
        .presentationBackground(Tema.card)
    }

    private func ruta(_ v: Val, _ symbol: String, _ namn: String, _ rad: String?) -> some View {
        let på: Bool = val == v
        return Button { val = v } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: symbol).font(.system(size: 18))
                Spacer(minLength: 0)
                Text(namn).font(.system(size: 15, weight: .semibold))
                Text(rad ?? " ").font(.system(size: 11)).opacity(på ? 0.7 : 1)
            }
            .foregroundStyle(på ? Tema.bg : Tema.text)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 88, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 18).fill(på ? Tema.text : Tema.card2))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Veckans sida

/// BESLUT B134 · METOD M78. Träningen över tid: V, M, 6M eller Å, med staplar delade i zoner och tid per pulszon.
struct TraningSida: View {
    let pass: [Pass]
    let maxpuls: Double?
    let idag: Int
    @State private var vald: PassPeriod

    init(pass: [Pass], maxpuls: Double?, idag: Int, period: PassPeriod = .month) {
        self.pass = pass
        self.maxpuls = maxpuls
        self.idag = idag
        _vald = State(initialValue: period)
    }

    var body: some View {
        let ö: PassPeriod.Overview = PassVecka.period(pass, period: vald, maxpuls: maxpuls, idag: idag)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer(minLength: 0)
                    PassPiller(val: [(PassPeriod.week, "V"), (PassPeriod.month, "M"),
                                     (PassPeriod.halfYear, "6M"), (PassPeriod.year, "Å")],
                               valt: vald, välj: { (p: PassPeriod) -> Void in vald = p })
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(PassFlikText.rubrik(ö)).font(.system(size: 14)).foregroundStyle(Tema.dim)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(PassFlikText.timmar(ö.seconds))
                            .font(.system(size: 52, weight: .light))
                            .monospacedDigit()
                            .foregroundStyle(Tema.text)
                        Text("h").font(.system(size: 18)).foregroundStyle(Tema.dim)
                    }
                    Text(PassFlikText.underrad(ö)).font(.system(size: 13)).foregroundStyle(Tema.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)

                TraningStaplar(oversikt: ö)
                    .padding(.top, 10)

                zonkort(ö)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Tema.bg)
        .navigationTitle("Träningen")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func zonkort(_ ö: PassPeriod.Overview) -> some View {
        let med: [PassZones.Share] = ö.zones.filter { (z: PassZones.Share) -> Bool in z.zone >= 1 && z.seconds > 0 }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Tid per pulszon").font(.headline).foregroundStyle(Tema.text)
            if maxpuls == nil {
                Text("Pulszonerna visas när maxpulsen är känd.")
                    .font(.footnote)
                    .foregroundStyle(Tema.dim)
            } else {
                ZonRemsa(zoner: ö.zones, höjd: 10)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    ForEach(med, id: \.zone) { (z: PassZones.Share) in
                        HStack(spacing: 5) {
                            Circle().fill(PassZonTrappa.color(z.zone)).frame(width: 8, height: 8)
                            Text(PassZonText.namn(z.zone) + " " + PassFlikText.timmar(z.seconds))
                                .font(.system(size: 12))
                                .foregroundStyle(Tema.dim)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tema.card, in: RoundedRectangle(cornerRadius: 24))
    }
}

/// BESLUT B134 · BESLUT B163. Staplarna för en period: delade i zoner (zon 1 underst), den sista med en ring. Inget snitt.
struct TraningStaplar: View {
    let oversikt: PassPeriod.Overview

    private let höjd: CGFloat = 130

    var body: some View {
        let staplar: [PassPeriod.Bucket] = oversikt.buckets
        let störst: Double = max(1, staplar.map { (b: PassPeriod.Bucket) -> Double in b.summary.seconds }.max() ?? 1)
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(staplar.enumerated()), id: \.offset) { (e: (offset: Int, element: PassPeriod.Bucket)) in
                let sista: Bool = e.offset == staplar.count - 1
                VStack(spacing: 6) {
                    stapel(e.element, störst: störst, sista: sista)
                        .frame(height: höjd, alignment: .bottom)
                    Text(PassFlikText.stapel(e.element, period: oversikt.period))
                        .font(.system(size: 11, weight: sista ? .semibold : .regular))
                        .foregroundStyle(sista ? Tema.text : Tema.dim)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stapel(_ b: PassPeriod.Bucket, störst: Double, sista: Bool) -> some View {
        let s: Double = b.summary.seconds
        let h: CGFloat = s > 0 ? max(4, höjd * CGFloat(s / störst)) : 4
        let zoner: [PassZones.Share] = b.summary.zones.filter { (z: PassZones.Share) -> Bool in z.seconds > 0 }
        let zonsumma: Double = max(1, zoner.reduce(0) { (a: Double, z: PassZones.Share) -> Double in a + z.seconds })
        return Group {
            if s <= 0 {
                Tema.card2
            } else if zoner.isEmpty {
                Color(rgb: 0x4A565D)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(zoner.reversed()), id: \.zone) { (z: PassZones.Share) in
                        PassZonTrappa.color(z.zone)
                            .frame(height: h * CGFloat(z.seconds / zonsumma))
                    }
                }
            }
        }
        .frame(maxWidth: 34)
        .frame(height: h)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(Tema.text, lineWidth: sista ? 2 : 0)
                .padding(-3)
        )
    }
}

// MARK: - Alla pass

/// BESLUT B163 · METOD M88. Alla sparade pass, vecka för vecka (senaste först): rubriken, antalet och tiden, och en rad
/// per pass som öppnar passet. Bara det som är, ingen jämförelse.
struct AllaPassSida: View {
    let pass: [Pass]
    let idag: Int
    /// Maxpulsen för konditionstalet i ett steptest, och för zonremsan, som på fliken.
    let maxpuls: Double?
    let zonMaxpuls: Double?
    let öppna: (Pass) -> Void

    var body: some View {
        let veckor: [PassDays.Week] = PassDays.weeks(pass, dayOf: { (p: Pass) -> Int in KonditionModell.dag(för: p) })
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(veckor, id: \.weekStart) { (v: PassDays.Week) in
                    HStack(alignment: .firstTextBaseline) {
                        Text(PassFlikText.veckorubrik(v.weekStart, idag: idag))
                            .font(.headline)
                            .foregroundStyle(Tema.text)
                        Spacer(minLength: 8)
                        Text("\(v.passes.count) pass · " + PassFormat.short(v.seconds))
                            .font(Font.system(size: 13).monospacedDigit())
                            .foregroundStyle(Tema.dim)
                    }
                    .padding(.top, 14)
                    .padding(.horizontal, 4)
                    ForEach(v.passes) { (p: Pass) in
                        Button { öppna(p) } label: {
                            PassRow(pass: p, maxpuls: maxpuls, zonMaxpuls: zonMaxpuls, idag: idag)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(Tema.bg)
        .navigationTitle("Alla pass")
        .navigationBarTitleDisplayMode(.inline)
    }
}
