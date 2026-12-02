import SwiftUI
import Night
import Paslag

/// BESLUT B173 · METOD M89
/// Påslaget: dygnets kurva 0–3 som ett kort på Morgon och en egen sida. Vyerna tar sin data som värden (`PaslagDag`,
/// `PaslagSida`), så att provet ritar dem; räkningen bor i IdunnKit-modulen `Paslag`. Kortet ritas bara när kurvan finns
/// (BESLUT B65): `PaslagDag.ur` ger `nil` utan värden, och Morgon får sidorna genom miljövärdet `paslag`.

// MARK: Värdena

/// Ett dygns kurva som värden. Minuterna är Unix-minuter; axeln går från nattens insomning till dygnets slut eller nu.
struct PaslagDag: Equatable {
    /// En 5-minutersmedian av kurvan (0–3) vid hinkens mitt.
    struct Punkt: Equatable {
        let minut: Int
        let värde: Double
    }

    /// Ett pass i kurvan, med ett namn när det har ett ("Bastu").
    struct Passmärke: Equatable {
        let start: Int
        let slut: Int
        let namn: String?
        /// BESLUT B174. Passlistans symbol för typen (`PassFormat.symbol`), som ritas när namnet inte ryms.
        var symbol: String? = nil
    }

    let dag: WakeDay
    let start: Int
    let slut: Int
    let punkter: [Punkt]
    let sömn: [ClosedRange<Int>]
    let pass: [Passmärke]
    let tal: Paslag.DayNumbers
    /// Vakna minuter utanför pass: lugnt, påslag, högt.
    let minuterPerNivå: [Int]
    /// Sekunder öster om Greenwich, för klockslagen under axeln.
    var zon: Int = 0
}

extension PaslagDag {
    /// 5-minutersmedianer ur `curve.values` mellan `start` och `slut`, dygnets tal och minuterna per nivå. `nil` när
    /// kurvan inte har något värde i spannet (BESLUT B65).
    static func ur(curve: Paslag.Curve, dag: WakeDay, start: Int, slut: Int, sömn: [ClosedRange<Int>],
                   pass: [Passmärke], nätter: [Paslag.Night], dagnummer: Int, rules: Paslag.Rules = Paslag.Rules(),
                   zon: Int = 0) -> PaslagDag? {
        guard slut > start else { return nil }
        var hinkar: [Int: [Double]] = [:]
        for (m, v) in curve.values {
            if m < start || m >= slut { continue }
            hinkar[(m - start) / 5, default: []].append(v)
        }
        if hinkar.isEmpty { return nil }
        var punkter: [Punkt] = []
        for i in hinkar.keys.sorted() {
            let v: [Double] = (hinkar[i] ?? []).sorted()
            let n: Int = v.count
            if n == 0 { continue }
            let median: Double = n % 2 == 1 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2
            punkter.append(Punkt(minut: start + i * 5 + 2, värde: median))
        }
        var nivåer: [Int] = [0, 0, 0]
        for (m, v) in curve.values {
            if m < start || m >= slut { continue }
            if curve.dayOf[m] != dagnummer || curve.night.contains(m) || curve.inSession.contains(m) { continue }
            switch Paslag.level(v, rules: rules) {
            case .calm: nivåer[0] += 1
            case .elevated: nivåer[1] += 1
            case .high: nivåer[2] += 1
            }
        }
        let tal: Paslag.DayNumbers = Paslag.dayNumbers(nights: nätter, curve: curve, day: dagnummer, rules: rules)
        return PaslagDag(dag: dag, start: start, slut: slut, punkter: punkter, sömn: sömn, pass: pass, tal: tal,
                         minuterPerNivå: nivåer, zon: zon)
    }

    /// Andelen av nattens sömn i högt, som "12 %", eller "–" utan natt.
    var sömnIHögt: String {
        guard let v = tal.sleepHigh else { return "–" }
        return "\(Int((v * 100).rounded())) %"
    }

    /// Kortets tre tal i ord, för skärmläsaren.
    var etikett: String {
        func ord(_ min: Int) -> String { "\(min / 60) timmar och \(min % 60) minuter" }
        return "Påslag. Högt utanför pass " + ord(tal.highOutsideSessions) + ". I pass " + ord(tal.highInSessions)
            + ". Sömn i högt " + sömnIHögt + "."
    }
}

/// Dagens dygn och dygnen bakåt (äldre, nyast sist, upp till 14), så att sidan kan visa dem som staplar.
struct PaslagSida: Equatable {
    let idag: PaslagDag
    let bakåt: [PaslagDag]
}

// MARK: Miljövärdet

struct PaslagNyckel: EnvironmentKey {
    static let defaultValue: [WakeDay: PaslagSida] = [:]
}

extension EnvironmentValues {
    /// BESLUT B173. Påslagets sidor per morgon: Morgon ritar kortet bara när dagen finns här (B65).
    var paslag: [WakeDay: PaslagSida] {
        get { self[PaslagNyckel.self] }
        set { self[PaslagNyckel.self] = newValue }
    }
}

// MARK: Kurvan

/// Dygnets kurva: tidsaxel, skalan 0–3, sömnen som en tonad yta, kurvan färgad efter nivån och passen överst.
struct PaslagKurva: View {
    let dag: PaslagDag
    var höjd: CGFloat = 120

    var body: some View {
        Canvas { (ctx: inout GraphicsContext, size: CGSize) in
            teckna(ctx, size)
        }
        .frame(height: höjd)
        .accessibilityHidden(true)
    }

    /// METOD M89. Lugnt blågrått, påslag gult, högt rött.
    static func färg(_ v: Double) -> Color {
        switch Paslag.level(v) {
        case .calm: return Tema.pulse
        case .elevated: return Tema.yellow
        case .high: return Tema.red
        }
    }

    private func teckna(_ ctx: GraphicsContext, _ size: CGSize) {
        let W: CGFloat = size.width
        let H: CGFloat = size.height
        let pl: CGFloat = 16
        let pr: CGFloat = 4
        let pt: CGFloat = 20
        let pb: CGFloat = 18
        let iw: CGFloat = W - pl - pr
        let ih: CGFloat = H - pt - pb
        let t0: Double = Double(dag.start)
        let t1: Double = Double(dag.slut)
        guard iw > 0, ih > 0, t1 > t0 else { return }
        let xv = { (m: Double) -> CGFloat in pl + CGFloat((min(t1, max(t0, m)) - t0) / (t1 - t0)) * iw }
        let yv = { (v: Double) -> CGFloat in pt + ih - CGFloat(min(3, max(0, v)) / 3) * ih }

        // Linjerna vid 1 och 2, och skalan till vänster.
        for v in [1.0, 2.0] {
            var l: Path = Path()
            l.move(to: CGPoint(x: pl, y: yv(v)))
            l.addLine(to: CGPoint(x: W - pr, y: yv(v)))
            ctx.stroke(l, with: .color(Tema.track), style: StrokeStyle(lineWidth: 0.5))
        }
        var botten: Path = Path()
        botten.move(to: CGPoint(x: pl, y: yv(0)))
        botten.addLine(to: CGPoint(x: W - pr, y: yv(0)))
        ctx.stroke(botten, with: .color(Tema.line), style: StrokeStyle(lineWidth: 1))
        for v in 0...3 {
            ctx.etikett("\(v)", CGPoint(x: pl - 5, y: yv(Double(v))), storlek: 9, färg: Tema.faint, ankare: .trailing)
        }

        // Sömnen: en tonad kolumn över hela höjden.
        for r in dag.sömn {
            let a: CGFloat = xv(Double(r.lowerBound))
            let b: CGFloat = xv(Double(r.upperBound))
            if b <= a { continue }
            let rect: CGRect = CGRect(x: a, y: yv(3), width: b - a, height: yv(0) - yv(3))
            ctx.fill(Path(rect), with: .color(Tema.light.opacity(0.10)))
        }

        // Passen: en tonad kolumn över hela passets längd (som sömnen), under kurvan.
        for m in dag.pass {
            if m.slut < dag.start || m.start > dag.slut { continue }
            let a: CGFloat = xv(Double(m.start))
            let b: CGFloat = xv(Double(m.slut + 1))
            let rect: CGRect = CGRect(x: a, y: yv(3), width: max(2, b - a), height: yv(0) - yv(3))
            ctx.fill(Path(rect), with: .color(Tema.text.opacity(0.07)))
        }

        // Kurvan: varje bit färgas efter nivån, och glapp bryter linjen.
        let p: [PaslagDag.Punkt] = dag.punkter
        if p.count == 1 {
            let c: CGPoint = CGPoint(x: xv(Double(p[0].minut)), y: yv(p[0].värde))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3)),
                     with: .color(Self.färg(p[0].värde)))
        }
        if p.count >= 2 {
            for i in 1..<p.count {
                let a: PaslagDag.Punkt = p[i - 1]
                let b: PaslagDag.Punkt = p[i]
                if b.minut - a.minut > 5 { continue }
                let pa: CGPoint = CGPoint(x: xv(Double(a.minut)), y: yv(a.värde))
                let pb2: CGPoint = CGPoint(x: xv(Double(b.minut)), y: yv(b.värde))
                let c: Color = Self.färg((a.värde + b.värde) / 2)
                var yta: Path = Path()
                yta.move(to: CGPoint(x: pa.x, y: yv(0)))
                yta.addLine(to: pa)
                yta.addLine(to: pb2)
                yta.addLine(to: CGPoint(x: pb2.x, y: yv(0)))
                yta.closeSubpath()
                ctx.fill(yta, with: .color(c.opacity(0.12)))
                var linje: Path = Path()
                linje.move(to: pa)
                linje.addLine(to: pb2)
                ctx.stroke(linje, with: .color(c), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }

        // Passen: ett streck över hela passet överst, med namnet ovanför; ryms det inte ritas passlistans symbol för typen
        // (första bokstaven när passet saknar symbol).
        var fri: CGFloat = 0
        for m in dag.pass.sorted(by: { (a: PaslagDag.Passmärke, b: PaslagDag.Passmärke) -> Bool in a.start < b.start }) {
            if m.slut < dag.start || m.start > dag.slut { continue }
            let a: CGFloat = xv(Double(m.start))
            let b: CGFloat = xv(Double(m.slut + 1))
            let rect: CGRect = CGRect(x: a, y: 12, width: max(3, b - a), height: 3)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Tema.text))
            let namn: String = m.namn ?? ""
            var ritat: Bool = false
            if !namn.isEmpty {
                let w: CGFloat = CGFloat(namn.count) * 5.5
                let mitt: CGFloat = min(max((a + b) / 2, pl + w / 2), W - pr - w / 2)
                let vänster: CGFloat = mitt - w / 2
                if vänster >= fri + 2 {
                    ctx.etikett(namn, CGPoint(x: mitt, y: 5), storlek: 9, färg: Tema.dim)
                    fri = vänster + w
                    ritat = true
                }
            }
            if ritat { continue }
            if let sym = m.symbol, !sym.isEmpty {
                let w: CGFloat = 10
                let mitt: CGFloat = min(max((a + b) / 2, pl + w / 2), W - pr - w / 2)
                let vänster: CGFloat = mitt - w / 2
                if vänster >= fri + 2 {
                    var bild: GraphicsContext.ResolvedImage = ctx.resolve(Image(systemName: sym))
                    bild.shading = .color(Tema.dim)
                    let sida: CGFloat = max(bild.size.width, bild.size.height, 1)
                    let faktor: CGFloat = w / sida
                    let bw: CGFloat = bild.size.width * faktor
                    let bh: CGFloat = bild.size.height * faktor
                    ctx.draw(bild, in: CGRect(x: mitt - bw / 2, y: 5 - bh / 2, width: bw, height: bh))
                    fri = vänster + w
                }
            } else if !namn.isEmpty {
                let text: String = String(namn.prefix(1))
                let w: CGFloat = 5.5
                let mitt: CGFloat = min(max((a + b) / 2, pl + w / 2), W - pr - w / 2)
                let vänster: CGFloat = mitt - w / 2
                if vänster >= fri + 2 {
                    ctx.etikett(text, CGPoint(x: mitt, y: 5), storlek: 9, färg: Tema.dim)
                    fri = vänster + w
                }
            }
        }

        // Klockslag var sjätte timme, i lokal tid.
        let förskjutning: Int = dag.zon / 60
        let första: Int = ((dag.start + förskjutning + 359) / 360) * 360 - förskjutning
        for m in stride(from: första, through: dag.slut, by: 360) {
            let x: CGFloat = xv(Double(m))
            ctx.etikett(Fmt.clock(minutes: Double(m + förskjutning)), CGPoint(x: x, y: H - 7), storlek: 9, färg: Tema.faint)
        }
    }
}

// MARK: Kortet på Morgon

/// Kortet: rubrik, kurvan och dygnets tre tal.
struct PaslagKort: View {
    let dag: PaslagDag

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Kortrubrik(text: "Påslag")
                Text("›").foregroundStyle(Tema.faint)
            }
            PaslagKurva(dag: dag, höjd: 96)
            HStack(alignment: .top, spacing: 8) {
                PaslagTal(namn: "Högt utanför pass", värde: Fmt.hm(minutes: Double(dag.tal.highOutsideSessions)))
                PaslagTal(namn: "I pass", värde: Fmt.hm(minutes: Double(dag.tal.highInSessions)))
                PaslagTal(namn: "Sömn i högt", värde: dag.sömnIHögt)
            }
        }
        .kort()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(dag.etikett)
    }
}

/// Ett av dygnets tal: värdet i siffror och namnet under.
struct PaslagTal: View {
    let namn: String
    let värde: String
    var storlek: CGFloat = 15

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(värde)
                .font(Tema.mono(storlek, .bold))
                .foregroundStyle(värde == "–" ? Tema.faint : Tema.text)
            Text(namn)
                .font(.system(size: 10))
                .foregroundStyle(Tema.dim)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Sidan

/// Sidan: dygnet i detalj, nivåerna med tid och dygnen bakåt.
struct PaslagSkarm: View {
    let sida: PaslagSida

    private var dag: PaslagDag { sida.idag }

    private var nivåer: [(namn: String, gräns: String, färg: Color, minuter: Int)] {
        let m: [Int] = dag.minuterPerNivå.count == 3 ? dag.minuterPerNivå : [0, 0, 0]
        return [
            (namn: "Lugnt", gräns: "under 1", färg: Tema.pulse, minuter: m[0]),
            (namn: "Påslag", gräns: "1–2", färg: Tema.yellow, minuter: m[1]),
            (namn: "Högt", gräns: "från 2", färg: Tema.red, minuter: m[2]),
        ]
    }

    private var dygn: [PaslagDag] { sida.bakåt + [sida.idag] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Påslag")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Tema.text)
                    Text(Fmt.weekday(dag.dag) + " " + Fmt.dayMonth(dag.dag))
                        .font(.system(size: 14))
                        .foregroundStyle(Tema.dim)
                }
                .padding(.horizontal, 2)
                PaslagKurva(dag: dag, höjd: 200)
                    .kort()
                HStack(alignment: .top, spacing: 8) {
                    PaslagTal(namn: "Högt utanför pass", värde: Fmt.hm(minutes: Double(dag.tal.highOutsideSessions)),
                              storlek: 22)
                    PaslagTal(namn: "I pass", värde: Fmt.hm(minutes: Double(dag.tal.highInSessions)), storlek: 22)
                    PaslagTal(namn: "Sömn i högt", värde: dag.sömnIHögt, storlek: 22)
                }
                .kort()
                nivåkort
                Text("Kurvan visar pulsen, och på natten också HRV, mot din egen vanliga nivå vid samma rörelse eller "
                     + "samma sömnstadium. Passen är märkta överst. Bastu och träning syns som högt påslag, och det är "
                     + "avsett: kroppen belastas.")
                    .font(.system(size: 12))
                    .foregroundStyle(Tema.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                bakåtkort
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Tema.bg)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// En rad per nivå: färgprick, namn, gräns och tid vaken utanför pass.
    private var nivåkort: some View {
        VStack(alignment: .leading, spacing: 10) {
            Kortrubrik(text: "Vaken utanför pass")
            ForEach(0..<nivåer.count, id: \.self) { (i: Int) in
                let n: (namn: String, gräns: String, färg: Color, minuter: Int) = nivåer[i]
                HStack(spacing: 8) {
                    Circle().fill(n.färg).frame(width: 8, height: 8)
                    Text(n.namn)
                        .font(.system(size: 14))
                        .foregroundStyle(Tema.text)
                    Text(n.gräns)
                        .font(.system(size: 12))
                        .foregroundStyle(Tema.faint)
                    Spacer(minLength: 8)
                    Text(Fmt.hm(minutes: Double(n.minuter)))
                        .font(Tema.mono(14))
                        .foregroundStyle(Tema.text)
                }
            }
        }
        .kort()
    }

    /// Dygnen bakåt: högt utanför pass och i pass, i minuter, med dagens siffra under.
    private var bakåtkort: some View {
        let delar: [[Double?]] = dygn.map { (d: PaslagDag) -> [Double?] in
            [Double(d.tal.highOutsideSessions), Double(d.tal.highInSessions)]
        }
        let etiketter: [String] = dygn.map { (d: PaslagDag) -> String in Fmt.dag(d.dag) }
        let störst: Double = dygn.map { (d: PaslagDag) -> Double in
            Double(d.tal.highOutsideSessions + d.tal.highInSessions)
        }.max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Kortrubrik(text: "Dygnen bakåt")
            StapelDiagram(delar: delar, färger: [Tema.pulse, Tema.pulse.opacity(0.45)], etiketter: etiketter,
                          ymax: max(30, störst * 1.1), höjd: 130)
            HStack(spacing: 12) {
                Tecken(färg: Tema.pulse, text: "högt utanför pass")
                Tecken(färg: Tema.pulse.opacity(0.45), text: "högt i pass")
            }
            .font(.system(size: 10))
            .foregroundStyle(Tema.dim)
        }
        .kort()
    }
}
