import SwiftUI
import Pass
import SleepNeed

/// BESLUT B187. Dagens pass på Morgon, ovanför stressen: samma rader som under veckan i fliken Pass (`PassRow`), och ett
/// tryck öppnar samma sida (`PassDetail`). Morgon får passen genom miljövärdet `morgonPass`, som stressen (`paslag`), så
/// att `MorningCardStack` fortfarande tar sin data som värden; utan värdet står inga rader.
struct MorgonPass {
    var saved: [Pass] = []
    /// Profilens maxpuls (konditionen i ett steptest); `nil` utan.
    var maxpuls: Double? = nil
    var actions = PassActions()

    /// Maxpulsen som zonerna räknas mot: profilens, annars den högsta i de sparade passen (som i fliken Pass).
    var zonMaxpuls: Double? { maxpuls ?? PassLoad.maxPulse(from: saved) }

    /// Passen på en dag (dagar sedan 1970-01-01, i telefonens zon), avslutade, tidigast först (som veckans remsa).
    func dag(_ d: Int) -> [Pass] {
        saved.filter { (p: Pass) -> Bool in PassDays.shows(p) && KonditionModell.dag(för: p) == d }
            .sorted { (a: Pass, b: Pass) -> Bool in a.start < b.start }
    }
}

struct MorgonPassNyckel: EnvironmentKey {
    static let defaultValue = MorgonPass()
}

extension EnvironmentValues {
    /// BESLUT B187. De sparade passen för Morgons rader.
    var morgonPass: MorgonPass {
        get { self[MorgonPassNyckel.self] }
        set { self[MorgonPassNyckel.self] = newValue }
    }
}

/// BESLUT B187. En rad per pass, som öppnar passet. Raden säger dagen ("Idag", "Igår" …) som i fliken Pass.
struct MorgonPassRader: View {
    let passen: [Pass]
    let pass: MorgonPass

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(passen) { (p: Pass) in
                NavigationLink {
                    MorgonPassSida(pass: p, alla: pass)
                } label: {
                    PassRow(pass: p, maxpuls: pass.maxpuls, zonMaxpuls: pass.zonMaxpuls)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Passets sida öppnad från Morgon: stänger sig själv när passet tas bort.
private struct MorgonPassSida: View {
    let pass: Pass
    let alla: MorgonPass
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PassDetail(pass: pass, actions: alla.actions, maxPulse: PassLoad.maxPulse(from: alla.saved),
                   konditionMaxpuls: alla.maxpuls, zonMaxpuls: alla.zonMaxpuls,
                   close: { dismiss() })
    }
}
