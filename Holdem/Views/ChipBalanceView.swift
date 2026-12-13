import SwiftUI

/// The user's chips: stacks of chips that grow with the balance, and the
/// balance itself. When it changes, chips fly into the stacks (a gain) or
/// out of them (a loss), and the number counts up or down to the new total.
struct ChipBalanceView: View {
    /// The balance to show, or `nil` while it's loading.
    let chips: Int?

    /// The number on screen, which counts toward `chips` when it changes.
    @State private var shown: Int?
    @State private var flights: [Flight] = []
    @State private var countTask: Task<Void, Never>?

    struct Flight: Identifiable {
        let id = UUID()
        let from: CGSize
        let to: CGSize
        var progress: CGFloat = 0
    }

    /// How long the number takes to count to the new total.
    static let countDuration: TimeInterval = 1.2
    static let flightDuration: TimeInterval = 0.7
    static let flightStagger: TimeInterval = 0.07

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            ChipStacks(chips: shown ?? 0)
                .overlay(alignment: .bottom) {
                    ZStack {
                        ForEach(flights) { flight in
                            ChipView()
                                .offset(x: flight.from.width + (flight.to.width - flight.from.width) * flight.progress,
                                        y: flight.from.height + (flight.to.height - flight.from.height) * flight.progress)
                        }
                    }
                    .allowsHitTesting(false)
                }
            Text(shown.map(Self.text) ?? "—")
                .font(.title.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(shown ?? 0)))
                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.map { "\($0.formatted()) chips" } ?? "Chips loading")
        .onAppear { shown = chips }
        .onChange(of: chips) { _, new in
            guard let new, let old = shown, new != old else {
                shown = new
                return
            }
            animate(from: old, to: new)
        }
    }

    /// The balance as shown: "6,500", or past a million, millions to
    /// three decimal places, e.g. "2.123 M".
    static func text(_ chips: Int) -> String {
        guard chips > 1_000_000 else { return chips.formatted() }
        let millions = (Double(chips) / 1_000_000).formatted(.number.precision(.fractionLength(3)))
        return "\(millions) M"
    }

    // MARK: - Animation

    private func animate(from old: Int, to new: Int) {
        let gain = new > old
        // More chips fly for bigger changes, within reason.
        let chipCount = min(10, max(3, abs(new - old) / 250))
        flights = (0..<chipCount).map { i in
            // Chips come in from, or go out to, below and to the left: toward the
            // middle of the screen, where they're won and lost.
            let far = CGSize(width: -140 - CGFloat(i % 4) * 25, height: 220 + CGFloat(i % 3) * 40)
            let stack = CGSize(width: CGFloat(i % 5) * 6 - 12, height: -20 - CGFloat(i % 3) * 6)
            return gain ? Flight(from: far, to: stack) : Flight(from: stack, to: far)
        }
        Task {
            // Let the chips appear before they move.
            try? await Task.sleep(for: .milliseconds(30))
            for index in flights.indices {
                withAnimation(.easeInOut(duration: Self.flightDuration).delay(Double(index) * Self.flightStagger)) {
                    flights[index].progress = 1
                }
            }
            let total = Self.flightDuration + Self.flightStagger * Double(flights.count)
            try? await Task.sleep(for: .seconds(total + 0.1))
            flights = []
        }
        // A gain counts up as the chips land; a loss counts down as they leave.
        count(from: old, to: new, after: gain ? Self.flightDuration * 0.6 : 0)
    }

    /// Steps the number from `old` to `new`, like a counter ratcheting.
    private func count(from old: Int, to new: Int, after delay: TimeInterval) {
        countTask?.cancel()
        countTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            let steps = 24
            for step in 1...steps {
                guard !Task.isCancelled else { return }
                let value = old + (new - old) * step / steps
                withAnimation(.snappy(duration: 0.08)) { shown = value }
                try? await Task.sleep(for: .seconds(Self.countDuration / Double(steps)))
            }
        }
    }
}

/// Stacks of chips that grow with the balance: one chip for every 250, up
/// to five stacks of twelve.
struct ChipStacks: View {
    let chips: Int

    static let chipsPerDisc = 250
    static let discsPerStack = 12
    static let maxStacks = 5
    private static let colors: [Color] = [
        Color(red: 0.80, green: 0.12, blue: 0.15),
        Color(red: 0.12, green: 0.35, blue: 0.80),
        Color(red: 0.10, green: 0.55, blue: 0.25),
        Color(red: 0.12, green: 0.12, blue: 0.14),
        Color(red: 0.45, green: 0.20, blue: 0.65),
    ]

    private var discs: Int {
        guard chips > 0 else { return 0 }
        let wanted = (chips + Self.chipsPerDisc - 1) / Self.chipsPerDisc
        return min(wanted, Self.discsPerStack * Self.maxStacks)
    }

    var body: some View {
        let stacks = stride(from: 0, to: discs, by: Self.discsPerStack).map { min(Self.discsPerStack, discs - $0) }
        HStack(alignment: .bottom, spacing: -4) {
            ForEach(Array(stacks.enumerated()), id: \.offset) { index, height in
                VStack(spacing: -6) {
                    ForEach(0..<height, id: \.self) { _ in
                        ChipDisc(color: Self.colors[index % Self.colors.count])
                    }
                }
                .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
            }
        }
        // Room for a full stack, so the layout doesn't jump as it grows.
        .frame(minHeight: CGFloat(Self.discsPerStack) * 5 + 10, alignment: .bottom)
        .animation(.easeOut(duration: 0.15), value: discs)
    }
}

/// One chip seen from the side, slightly from above.
private struct ChipDisc: View {
    let color: Color

    var body: some View {
        ZStack {
            Ellipse().fill(color)
            Ellipse().strokeBorder(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            Ellipse().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
        }
        .frame(width: 30, height: 11)
    }
}
