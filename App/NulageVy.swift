import SwiftUI
import Night

/// BESLUT B200. Mätningarna för kortet på Morgon, bara på dagens sida; `nil` (provet, en äldre morgon) ger inget kort.
struct NulägeIdag: Equatable {
    /// Senast först.
    var mätningar: [SpotCheck]

    static func dag(_ m: SpotCheck) -> WakeDay { dag(m.start) }

    static func dag(_ t: Date) -> WakeDay {
        WakeDay(t, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: t))
    }
}

struct NulägeNyckel: EnvironmentKey {
    static let defaultValue: NulägeIdag? = nil
}

extension EnvironmentValues {
    /// BESLUT B200. Nulägets mätningar till Morgon.
    var nuläge: NulägeIdag? {
        get { self[NulägeNyckel.self] }
        set { self[NulägeNyckel.self] = newValue }
    }
}

/// Texten för ett tal som saknas eller finns.
private enum NulägeText {
    static func tal(_ v: Double?) -> String { v.map { (x: Double) -> String in Fmt.num(x) } ?? "–" }

    static func vanligt(_ o: ClosedRange<Double>?) -> String {
        guard let o = o else { return " " }
        return "vanligt " + Fmt.num(o.lowerBound) + "–" + Fmt.num(o.upperBound)
    }
}

/// BESLUT B200. Kortet på Morgon: dagens senaste mätning, eller vad kortet gör.
struct NulägeKort: View {
    let mätning: SpotCheck?

    private var rad: String {
        guard let m = mätning else { return "Se puls och HRV direkt" }
        let tid: String = Fmt.clock(date: m.start)
        guard m.isDone || m.pulse != nil else { return tid + " · väntar på bandet" }
        return tid + " · puls " + NulägeText.tal(m.pulse) + " · HRV " + NulägeText.tal(m.rmssd)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Kortrubrik(text: "Nuläge")
                Text("›").foregroundStyle(Tema.faint)
            }
            Text(rad)
                .font(.system(size: 15))
                .foregroundStyle(Tema.text)
        }
        .kort()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Det senaste stressvärdet, som kurvan Stress slutar på.
struct NulägeStress: Equatable {
    var värde: Double
    var klockslag: String

    /// Dagens senaste punkt; `nil` utan kurva.
    static func ur(_ dag: PaslagDag?) -> NulägeStress? {
        guard let d = dag, let p = d.punkter.last else { return nil }
        return NulägeStress(värde: p.värde, klockslag: Fmt.clock(minutes: Double(p.minut + d.zon / 60)))
    }
}

/// Skärmen kopplad till modellen: strömmen går medan skärmen är öppen.
struct NulägeVy: View {
    @ObservedObject private var modell = NulägeModell.shared
    @ObservedObject private var paslag = PaslagModell.shared
    @EnvironmentObject private var recorder: Recorder

    var body: some View {
        NulägeSkärm(mätningar: modell.mätningar, pågår: modell.pågår, nu: modell.nu, puls: modell.puls,
                    hrv: modell.hrv, stress: NulägeStress.ur(paslag.sidor[NulägeIdag.dag(modell.nu)]?.idag),
                    väntan: väntan,
                    starta: { modell.starta() }, avbryt: { modell.avbryt() },
                    taBort: { (m: SpotCheck) -> Void in modell.taBort(m) })
            .onAppear { modell.öppna() }
            .onDisappear { modell.stäng() }
    }

    /// Varför pulsen inte syns än.
    private var väntan: String {
        if modell.passMäter { return "Ett pass mäter pulsen. Se den på fliken Pass." }
        if recorder.fetching { return "Bandet lämnar sin historik. Pulsen kommer när den är hämtad." }
        return "Söker pulsen från bandet"
    }
}

/// BESLUT B200 · BESLUT B201 · METOD M90. Nuläget som värden (provet ritar den): puls, HRV och stress just nu, knappen
/// för en mätning, den senaste mätningen och de tidigare.
struct NulägeSkärm: View {
    let mätningar: [SpotCheck]
    var pågår: SpotCheck? = nil
    var nu: Date = Date()
    var puls: Int? = nil
    var hrv: Double? = nil
    var stress: NulägeStress? = nil
    var väntan: String = ""
    var starta: () -> Void = {}
    var avbryt: () -> Void = {}
    var taBort: (SpotCheck) -> Void = { _ in }

    /// Så många tidigare mätningar visas.
    private static let visade = 14

    private var klara: [SpotCheck] {
        mätningar.filter { (m: SpotCheck) -> Bool in m.id != pågår?.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nuläge")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Tema.text)
                    .padding(.horizontal, 2)
                justNu
                if let p = pågår {
                    mäter(p)
                    knapp("Avbryt", fylld: false, avbryt)
                } else {
                    knapp("Mät för säkrare tal", fylld: true, starta)
                        .disabled(puls == nil)
                        .opacity(puls == nil ? 0.4 : 1)
                    Text("Talen ovan är den senaste minuten och svänger. En mätning räknar två minuter i vila och sparas, "
                         + "så att du kan jämföra. Den blir inget pass.")
                        .font(.system(size: 12))
                        .foregroundStyle(Tema.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
                if let m = klara.first { senaste(m) }
                if klara.count > 1 { tidigare }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Tema.bg)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Just nu

    private var justNu: some View {
        let vanligt: SpotCheck.Usual = SpotCheck.usual(for: SpotCheck(start: nu), in: klara)
        return VStack(alignment: .leading, spacing: 12) {
            Kortrubrik(text: "Just nu")
            HStack(alignment: .top, spacing: 8) {
                tal("Puls", puls.map { (p: Int) -> Double in Double(p) }, "slag/min", vanligt.pulse, storlek: 48)
                tal("HRV", hrv, "ms", vanligt.rmssd, storlek: 48)
            }
            if puls == nil {
                rad(väntan)
            } else if hrv == nil {
                rad("HRV kommer om en halv minut. Håll armen stilla.")
            }
            if let s = stress {
                HStack(spacing: 8) {
                    Circle().fill(PaslagKurva.färg(s.värde)).frame(width: 8, height: 8)
                    Text("Stress " + Fmt.num(s.värde, 1) + " · " + PaslagMatare.nivå(s.värde).lowercased())
                        .font(.system(size: 14))
                        .foregroundStyle(Tema.text)
                    Spacer(minLength: 8)
                    Text(s.klockslag)
                        .font(Tema.mono(12, .regular))
                        .foregroundStyle(Tema.dim)
                }
            }
        }
        .kort()
    }

    private func rad(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Tema.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Mäter

    private func mäter(_ m: SpotCheck) -> some View {
        let kvar: Double = max(0, m.end.timeIntervalSince(nu))
        let hela: Double = Double(SpotCheck.totalSeconds)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Mäter. Håll armen stilla")
                    .font(.system(size: 15))
                    .foregroundStyle(Tema.text)
                Spacer(minLength: 8)
                Text(PassFormat.minutes(kvar))
                    .font(Tema.mono(15))
                    .foregroundStyle(Tema.text)
            }
            ProgressView(value: min(1, max(0, 1 - kvar / hela)))
                .tint(Tema.pulse)
        }
        .kort()
    }

    // MARK: Den senaste

    private func senaste(_ m: SpotCheck) -> some View {
        let vanligt: SpotCheck.Usual = SpotCheck.usual(for: m, in: mätningar)
        return VStack(alignment: .leading, spacing: 12) {
            Kortrubrik(text: "Senaste mätningen", höger: tid(m))
            HStack(alignment: .top, spacing: 8) {
                tal("Puls", m.pulse, "slag/min", vanligt.pulse)
                tal("HRV", m.rmssd, "ms", vanligt.rmssd)
            }
            if let t = förklaring(m, vanligt) {
                Text(t)
                    .font(.system(size: 12))
                    .foregroundStyle(Tema.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .kort()
    }

    private func tal(_ namn: String, _ värde: Double?, _ enhet: String, _ område: ClosedRange<Double>?,
                     storlek: CGFloat = 34) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(namn)
                .font(.system(size: 12))
                .foregroundStyle(Tema.dim)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(NulägeText.tal(värde))
                    .font(Tema.mono(storlek, .bold))
                    .foregroundStyle(värde == nil ? Tema.faint : Tema.text)
                Text(enhet)
                    .font(.system(size: 11))
                    .foregroundStyle(Tema.dim)
            }
            Text(NulägeText.vanligt(område))
                .font(Tema.mono(11, .regular))
                .foregroundStyle(Tema.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func förklaring(_ m: SpotCheck, _ vanligt: SpotCheck.Usual) -> String? {
        if !m.isDone && m.pulse == nil { return "Talen räknas när bandet har lämnat sin historik." }
        if m.pulse == nil && m.rmssd == nil { return "Bandet har ingen data för mätningen." }
        if m.moved { return "Armen rörde sig, så HRV är osäker och mätningen räknas inte in i ditt vanliga." }
        if m.rmssd == nil { return "För få säkra slag för HRV." }
        if vanligt.pulse == nil && vanligt.rmssd == nil {
            return "Ditt vanliga visas efter \(Baseline.minNightsForRange) mätningar."
        }
        return nil
    }

    // MARK: De tidigare

    private var tidigare: some View {
        VStack(alignment: .leading, spacing: 10) {
            Kortrubrik(text: "Tidigare")
            ForEach(Array(klara.dropFirst().prefix(Self.visade))) { (m: SpotCheck) in
                HStack {
                    Text(tid(m))
                        .font(.system(size: 14))
                        .foregroundStyle(Tema.dim)
                    Spacer(minLength: 8)
                    Text("puls " + NulägeText.tal(m.pulse) + " · HRV " + NulägeText.tal(m.rmssd))
                        .font(Tema.mono(13))
                        .foregroundStyle(m.moved ? Tema.faint : Tema.text)
                }
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Ta bort", role: .destructive) { taBort(m) }
                }
            }
        }
        .kort()
    }

    private func tid(_ m: SpotCheck) -> String {
        Fmt.dayMonth(NulägeIdag.dag(m)) + " " + Fmt.clock(date: m.start)
    }

    private func knapp(_ text: String, fylld: Bool, _ gör: @escaping () -> Void) -> some View {
        Button(action: gör) {
            Text(text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(fylld ? Tema.bg : Tema.text)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(RoundedRectangle(cornerRadius: 18).fill(fylld ? Tema.text : Tema.card))
        }
        .buttonStyle(.plain)
    }
}
