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
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(stacks.enumerated()), id: \.offset) { index, height in
                ChipColumn(count: height, color: Self.colors[index % Self.colors.count])
                    .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
            }
        }
        // Room for a full stack, so the layout doesn't jump as it grows.
        .frame(minHeight: ChipColumn.height(for: Self.discsPerStack), alignment: .bottom)
        .animation(.easeOut(duration: 0.15), value: discs)
    }
}

/// A stack of chips standing upright, seen from the side and only a
/// little from above: each chip's edge is a band with a slightly curved
/// bottom, and only the top chip's face shows, as a thin oval.
private struct ChipColumn: View {
    let count: Int
    let color: Color

    static let width: CGFloat = 22
    /// Each chip's thickness, and how tall its face looks from this angle.
    static let thickness: CGFloat = 4
    static let faceHeight: CGFloat = 3

    static func height(for count: Int) -> CGFloat {
        CGFloat(count) * thickness + faceHeight
    }

    var body: some View {
        Canvas { context, size in
            let w = Self.width, t = Self.thickness, e = Self.faceHeight
            // The bottom chip's lower edge: its curve dips to the bottom.
            let base = size.height - e / 2
            for i in 0..<count {
                let bottom = base - CGFloat(i) * t
                let top = bottom - t
                // The edge: the band between the chip's top and bottom
                // outlines, the bottom one curving down in front.
                var edge = Path()
                edge.move(to: CGPoint(x: 0, y: top))
                edge.addLine(to: CGPoint(x: 0, y: bottom))
                edge.addQuadCurve(to: CGPoint(x: w, y: bottom), control: CGPoint(x: w / 2, y: bottom + e))
                edge.addLine(to: CGPoint(x: w, y: top))
                edge.closeSubpath()
                context.fill(edge, with: .color(color))
                // The white stripes around the edge.
                for x in [w * 0.15, w * 0.5, w * 0.85] {
                    let dip = e / 2 * (1 - pow((x - w / 2) / (w / 2), 2))
                    let stripe = CGRect(x: x - 1.25, y: top + 0.8 + dip, width: 2.5, height: t - 1.6)
                    context.fill(Path(stripe), with: .color(.white.opacity(0.9)))
                }
                // A thin dark line between chips.
                var seam = Path()
                seam.move(to: CGPoint(x: 0, y: bottom))
                seam.addQuadCurve(to: CGPoint(x: w, y: bottom), control: CGPoint(x: w / 2, y: bottom + e))
                context.stroke(seam, with: .color(.black.opacity(0.35)), lineWidth: 0.5)
            }
            // The top chip's face, barely seen.
            if count > 0 {
                let top = base - CGFloat(count) * t
                let face = Path(ellipseIn: CGRect(x: 0, y: top - e / 2, width: w, height: e))
                context.fill(face, with: .color(color))
                context.fill(face, with: .color(.white.opacity(0.25)))
                context.stroke(face, with: .color(.black.opacity(0.35)), lineWidth: 0.5)
            }
        }
        .frame(width: Self.width, height: Self.height(for: count))
    }
}
