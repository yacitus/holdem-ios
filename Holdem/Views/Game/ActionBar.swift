import SwiftUI

/// The app user's betting actions, from `legalActions` (API §10.4).
struct ActionBar: View {
    let legal: LegalActions
    let bigBlind: Int
    let isSending: Bool
    let act: (_ action: String, _ amount: Int?) -> Void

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
                    RaiseButton(isBet: option.action == "bet", min: min, max: option.max ?? min,
                                step: Swift.max(1, bigBlind / 2)) { total in
                        act(option.action, total)
                    }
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

/// The Bet or Raise button. It has no amount until it's pressed and held: a
/// vertical slider pops up above it, and sliding up picks the amount, from
/// the smallest allowed at the bottom to the largest at the top, shown on the
/// button. Letting go bets or raises that much; sliding back down onto the
/// button clears the amount, and letting go there doesn't bet.
private struct RaiseButton: View {
    let isBet: Bool
    let min: Int
    let max: Int
    /// The amounts go up in these steps (half a big blind), except the largest.
    let step: Int
    let act: (Int) -> Void

    @Environment(\.isEnabled) private var isEnabled
    /// Whether the finger is down, showing the slider.
    @State private var holding = false
    /// How far up the slider the finger is, 0 to 1; `nil` while it's on the
    /// button (no amount).
    @State private var fraction: Double?
    /// For VoiceOver, which can't slide: the amount picked by swiping.
    @State private var spokenAmount: Int?

    /// The slider's length, and the gap between it and the button.
    static let trackHeight: CGFloat = 240
    static let gap: CGFloat = 8
    static let trackWidth: CGFloat = 44

    private var amount: Int? { fraction.map(amount(at:)) }

    /// The amount at a point on the slider, rounded to the step.
    private func amount(at fraction: Double) -> Int {
        guard max > min else { return max }
        if fraction >= 1 { return max }
        let raw = Double(max - min) * fraction
        let stepped = min + Int((raw / Double(step)).rounded()) * step
        return Swift.min(max, Swift.max(min, stepped))
    }

    private var title: String {
        guard let amount else { return isBet ? "Bet" : "Raise" }
        return isBet ? "Bet \(amount)" : "Raise to \(amount)"
    }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: ActionLayout.labelHeight)
            // Sized and shaped like the other (bordered prominent) buttons.
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.green.opacity(holding ? 0.75 : 1)))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
            .overlay(alignment: .top) {
                if holding {
                    track
                        .offset(y: -(Self.trackHeight + Self.gap))
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                        .allowsHitTesting(false)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard isEnabled else { return }
                        if !holding {
                            withAnimation(.easeOut(duration: 0.15)) { holding = true }
                        }
                        // The finger's height above the button's top, past the gap.
                        let above = -value.location.y - Self.gap
                        let new: Double? = above > 0 ? Swift.min(1, Double(above / Self.trackHeight)) : nil
                        let before = amount
                        fraction = new
                        if amount != before { Haptics.selection() }
                    }
                    .onEnded { _ in
                        let picked = amount
                        withAnimation(.easeIn(duration: 0.12)) { holding = false }
                        fraction = nil
                        if let picked, isEnabled { act(picked) }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(spokenAmount.map { isBet ? "Bet \($0)" : "Raise to \($0)" } ?? (isBet ? "Bet" : "Raise"))
            .accessibilityHint("Swipe up or down to choose the amount, then double-tap.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAdjustableAction { direction in
                let current = spokenAmount ?? min - step
                switch direction {
                case .increment: spokenAmount = Swift.min(max, Swift.max(min, current + step))
                case .decrement: spokenAmount = current - step < min ? nil : current - step
                @unknown default: break
                }
            }
            .accessibilityAction {
                if let spokenAmount { act(spokenAmount) }
            }
    }

    /// The slider: a track filling up from the bottom to the finger, with the
    /// smallest and largest amounts at its ends.
    private var track: some View {
        let filled = fraction ?? 0
        return VStack(spacing: 4) {
            Text(verbatim: "\(max)")
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.black.opacity(0.7))
                Capsule()
                    .fill(Color.green)
                    .frame(height: Swift.max(Self.trackWidth - 16, (Self.trackHeight - 40) * filled))
                    .opacity(fraction == nil ? 0 : 1)
                    .padding(8)
            }
            .frame(width: Self.trackWidth)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.6), lineWidth: 1.5))
            Text(verbatim: "\(min)")
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .frame(height: Self.trackHeight)
        .padding(.horizontal, 6)
        .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
    }
}

/// Where the action buttons go, shared by `ActionBar` and `PreselectBar` so
/// that when the turn comes each button appears just where the tentative
/// one was: four equal slots, Fold, Check or Call, Bet or Raise, All-in, of
/// one height.
enum ActionLayout {
    static let rowSpacing: CGFloat = 10
    static let spacing: CGFloat = 8
    /// Two lines of a button's text ("Raise to 100").
    static let labelHeight: CGFloat = 36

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
