import SwiftUI

/// The app user's betting actions, from `legalActions` (API §10.4).
struct ActionBar: View {
    let legal: LegalActions
    let bigBlind: Int
    let isSending: Bool
    let act: (_ action: String, _ amount: Int?) -> Void

    /// The street total for a bet or raise.
    @State private var amount: Double = 0

    private var betOption: LegalActions.Option? { legal.option("raise") ?? legal.option("bet") }

    var body: some View {
        VStack(spacing: 10) {
            if let option = betOption, let min = option.min, let max = option.max, max > min {
                HStack {
                    Text("\(Int(amount))")
                        .font(.headline.monospacedDigit())
                        .frame(minWidth: 56, alignment: .leading)
                    // Half a big blind at a time, but never more than the
                    // range: Slider traps when the step is bigger.
                    Slider(value: $amount, in: Double(min)...Double(max),
                           step: Double(Swift.min(Swift.max(1, bigBlind / 2), max - min)))
                }
            }
            HStack(spacing: 8) {
                if legal.option("fold") != nil, legal.toCall > 0 {
                    button("Fold", tint: .red) { act("fold", nil) }
                }
                if legal.option("check") != nil {
                    button("Check", tint: .blue) { act("check", nil) }
                }
                if let call = legal.option("call") {
                    button("Call \(call.amount ?? legal.toCall)", tint: .blue) { act("call", nil) }
                }
                if let option = betOption, let min = option.min {
                    let total = Swift.max(min, Int(amount))
                    let label = option.action == "bet" ? "Bet \(total)" : "Raise to \(total)"
                    button(label, tint: .green) { act(option.action, total) }
                }
                if let allIn = legal.option("all_in") {
                    button("All-in \(allIn.amount ?? 0)", tint: .orange) { act("all_in", nil) }
                }
            }
        }
        .disabled(isSending)
        .onAppear { amount = Double(betOption?.min ?? 0) }
        .onChange(of: legal) { _, _ in amount = Double(betOption?.min ?? 0) }
    }

    private func button(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }
}

/// While the user waits for their turn: Fold, and Check or Call, to pick in
/// advance. Each has a checkbox; picking one unpicks any other, and picking
/// the checked one again unpicks it.
struct PreselectBar: View {
    /// What calling costs now (0: checking is free).
    let toCall: Int
    let selection: GameSession.Preselection?
    let select: (GameSession.Preselection?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            option("Fold", .fold, tint: .red)
            if toCall == 0 {
                option("Check", .check, tint: .blue)
            } else {
                option("Call \(toCall)", .call(toCall), tint: .blue)
            }
        }
    }

    private func option(_ title: String, _ value: GameSession.Preselection, tint: Color) -> some View {
        let checked = selection == value
        return Button {
            select(checked ? nil : value)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.title3)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
        }
        // Checked, it's filled in like the turn's own buttons; unchecked, it
        // stays an outline, a tentative choice.
        .buttonStyle(.bordered)
        .tint(tint)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(checked ? 0.45 : 0)))
        .accessibilityLabel(title)
        .accessibilityValue(checked ? "Selected" : "Not selected")
        .accessibilityHint("Takes this action when your turn comes")
    }
}
