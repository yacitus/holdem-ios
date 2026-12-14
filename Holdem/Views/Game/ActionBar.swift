import SwiftUI

/// The app user's betting actions, from `legalActions` (API §10.4).
struct ActionBar: View {
    let legal: LegalActions
    let bigBlind: Int
    let isSending: Bool
    let act: (_ action: String, _ amount: Int?) -> Void

    /// The street total for a bet or raise.
    @State private var amount: Double = 0
    /// Whether taps count yet. The bar replaces the tentative buttons (or
    /// nothing) the moment the turn comes, so a tap already on its way, meant
    /// for "Check", could land on whatever's here now, like "All-in". Taps
    /// are ignored for a moment after the bar appears, while it fades in.
    @State private var armed = false
    /// Fades the bar in over `armDelay`.
    @State private var faded = true

    /// How long after the bar appears taps start to count.
    static let armDelay: Duration = .milliseconds(500)

    private var betOption: LegalActions.Option? { legal.option("raise") ?? legal.option("bet") }

    var body: some View {
        VStack(spacing: ActionLayout.rowSpacing) {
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
                .frame(height: ActionLayout.sliderHeight)
            } else {
                ActionLayout.sliderSpace
            }
            // Each action has its own slot, empty when it can't be taken, so
            // the buttons sit where the tentative ones (`PreselectBar`) did.
            HStack(spacing: ActionLayout.spacing) {
                if legal.option("fold") != nil, legal.toCall > 0 {
                    button("Fold", tint: .red) { act("fold", nil) }
                } else {
                    ActionLayout.emptySlot
                }
                if legal.option("check") != nil {
                    button("Check", tint: .blue) { act("check", nil) }
                } else if let call = legal.option("call") {
                    button("Call \(call.amount ?? legal.toCall)", tint: .blue) { act("call", nil) }
                } else {
                    ActionLayout.emptySlot
                }
                if let option = betOption, let min = option.min {
                    let total = Swift.max(min, Int(amount))
                    let label = option.action == "bet" ? "Bet \(total)" : "Raise to \(total)"
                    button(label, tint: .green) { act(option.action, total) }
                } else {
                    ActionLayout.emptySlot
                }
                if let allIn = legal.option("all_in") {
                    button("All-in \(allIn.amount ?? 0)", tint: .orange) { act("all_in", nil) }
                } else {
                    ActionLayout.emptySlot
                }
            }
        }
        .disabled(isSending)
        .opacity(faded ? 0.4 : 1)
        // Swallows taps (rather than letting them through to what's behind).
        .overlay {
            if !armed {
                Color.clear.contentShape(Rectangle())
            }
        }
        .task(id: legal) {
            armed = false
            faded = true
            withAnimation(.easeIn(duration: 0.5)) { faded = false }
            try? await Task.sleep(for: Self.armDelay)
            guard !Task.isCancelled else { return }
            armed = true
        }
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
                .frame(maxWidth: .infinity)
                .frame(height: ActionLayout.labelHeight)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }
}

/// Where the action buttons go, shared by `ActionBar` and `PreselectBar` so
/// that when the turn comes each button appears just where the tentative
/// one was: a row for the bet slider (kept even when there's none), then four
/// equal slots, Fold, Check or Call, Bet or Raise, All-in, of one height.
enum ActionLayout {
    static let rowSpacing: CGFloat = 10
    static let spacing: CGFloat = 8
    static let sliderHeight: CGFloat = 30
    /// Two lines of a button's text ("Raise to 100").
    static let labelHeight: CGFloat = 36

    static var sliderSpace: some View { Color.clear.frame(height: sliderHeight) }
    static var emptySlot: some View { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
}

/// While the user waits for their turn: Fold, and Check or Call, to pick in
/// advance, in the slots where the turn's own Fold and Check or Call buttons
/// will appear (`ActionLayout`). Each has a checkbox; picking one unpicks
/// any other, and picking the checked one again unpicks it.
struct PreselectBar: View {
    /// What calling costs now (0: checking is free).
    let toCall: Int
    let selection: GameSession.Preselection?
    let select: (GameSession.Preselection?) -> Void

    var body: some View {
        VStack(spacing: ActionLayout.rowSpacing) {
            ActionLayout.sliderSpace
            HStack(spacing: ActionLayout.spacing) {
                option("Fold", .fold, tint: .red)
                if toCall == 0 {
                    option("Check", .check, tint: .blue)
                } else {
                    option("Call \(toCall)", .call(toCall), tint: .blue)
                }
                ActionLayout.emptySlot
                ActionLayout.emptySlot
            }
        }
    }

    private func option(_ title: String, _ value: GameSession.Preselection, tint: Color) -> some View {
        let checked = selection == value
        return Button {
            select(checked ? nil : value)
        } label: {
            // The checkbox over the name, to fit a quarter of the width.
            VStack(spacing: 1) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.body)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: ActionLayout.labelHeight)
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
