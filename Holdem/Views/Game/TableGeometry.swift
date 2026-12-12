import SwiftUI

/// The poker table seen from the app user's seat at one end, looking
/// across it: a long, rounded table in perspective. The near end is at the
/// bottom and widest; the straight sides narrow toward the far end, which
/// looks nearly flat.
///
/// On the floor plan, in meters, the table is a superellipse (a rectangle
/// with generously rounded corners): x across, z along its length, with the
/// user's end at z = -`halfLength`. The camera is behind and above that end,
/// looking at the middle. The projected outline is fitted to `rect`, the
/// space the table's outer rim may fill: as wide as it is, stretched a little
/// taller if there's room, and at its bottom.
nonisolated struct TableGeometry {
    /// The felt's half-width and half-length.
    static let halfWidth: CGFloat = 1.0
    static let halfLength: CGFloat = 1.6
    /// How square the corners are (2 would be an ellipse).
    static let squareness: CGFloat = 5
    /// The black leather ring around the felt, and the wood rim around that.
    static let leather: CGFloat = 0.08
    static let wood: CGFloat = 0.05
    /// The camera: this high above the tabletop, this far back from the
    /// felt's near end, looking at the table's middle.
    static let eyeHeight: CGFloat = 1.8
    static let eyeBack: CGFloat = 0.8
    static var pitch: CGFloat { atan2(eyeHeight, halfLength + eyeBack) }
    /// How much taller than true the table may be stretched to fill `rect`.
    static let maxStretch: CGFloat = 1.3

    /// The outer rim's grow (felt plus leather plus wood).
    static var rimGrow: CGFloat { leather + wood }
    /// Where the seats sit: on the leather ring.
    static var seatGrow: CGFloat { leather / 2 }

    let rect: CGRect
    private let scaleX: CGFloat
    private let scaleY: CGFloat
    private let offsetX: CGFloat
    private let offsetY: CGFloat

    init(rect: CGRect) {
        self.rect = rect
        let points = Self.outlinePoints(grow: Self.rimGrow).map(Self.raw)
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        scaleX = rect.width / (maxX - minX)
        scaleY = min(rect.height / (maxY - minY), scaleX * Self.maxStretch)
        offsetX = rect.minX - minX * scaleX
        offsetY = rect.maxY - maxY * scaleY
    }

    /// The top of the table's outer rim on screen.
    var top: CGFloat {
        Self.outlinePoints(grow: Self.rimGrow).map { point($0.x, $0.y).y }.min()!
    }

    /// The camera's view of a point on the table's plane, before fitting:
    /// x to the right, y down.
    static func raw(_ point: CGPoint) -> CGPoint {
        let (x, z) = (point.x, point.y)
        // From the camera at (0, eyeHeight, -(halfLength + eyeBack)),
        // tilted down by `pitch`.
        let vy = -eyeHeight, vz = z + halfLength + eyeBack
        let depth = vz * cos(pitch) - vy * sin(pitch)
        let up = vy * cos(pitch) + vz * sin(pitch)
        return CGPoint(x: x / depth, y: -up / depth)
    }

    /// A point on the table's plane (meters), on screen.
    func point(_ x: CGFloat, _ z: CGFloat) -> CGPoint {
        let p = Self.raw(CGPoint(x: x, y: z))
        return CGPoint(x: offsetX + p.x * scaleX, y: offsetY + p.y * scaleY)
    }

    /// The table's outline grown outward by `grow` meters, as floor-plan
    /// points.
    static func outlinePoints(grow: CGFloat, steps: Int = 240) -> [CGPoint] {
        (0..<steps).map { i in
            planPoint(radians: 2 * CGFloat.pi * CGFloat(i) / CGFloat(steps), grow: grow)
        }
    }

    /// A point on the outline grown by `grow`, at `radians` around it.
    static func planPoint(radians a: CGFloat, grow: CGFloat) -> CGPoint {
        func power(_ v: CGFloat) -> CGFloat {
            (v < 0 ? -1 : 1) * pow(abs(v), 2 / squareness)
        }
        return CGPoint(x: (halfWidth + grow) * power(cos(a)), y: (halfLength + grow) * power(sin(a)))
    }

    /// The table's outline grown by `grow`, on screen.
    func outline(grow: CGFloat) -> Path {
        Path { path in
            let points = Self.outlinePoints(grow: grow).map { point($0.x, $0.y) }
            path.addLines(points)
            path.closeSubpath()
        }
    }

    /// A point on the outline grown by `grow`, at `degrees` around it: 270 is
    /// the user's end, 90 the far end, 180 the left side.
    func rimPoint(degrees: Double, grow: CGFloat = TableGeometry.seatGrow) -> CGPoint {
        let p = Self.planPoint(radians: degrees * .pi / 180, grow: grow)
        return point(p.x, p.y)
    }

    /// Where the board goes: a little toward the user's end of the felt.
    var boardCenter: CGPoint { point(0, -0.68) }
}

/// The table: a rich woodgrain rim, a black leather ring, and green felt
/// with a subtle texture, all in perspective.
struct PerspectiveTable: View {
    let geometry: TableGeometry
    /// The size of the space the table is drawn in (gradients are placed
    /// relative to it).
    let size: CGSize

    var body: some View {
        let rim = geometry.outline(grow: TableGeometry.rimGrow)
        let leather = geometry.outline(grow: TableGeometry.leather)
        let felt = geometry.outline(grow: 0)
        // The leather ring alone: its outline with the felt cut out.
        let ring = Path { path in
            path.addPath(leather)
            path.addPath(felt)
        }
        let box = CGRect(x: geometry.rect.minX, y: geometry.top,
                         width: geometry.rect.width, height: geometry.rect.maxY - geometry.top)
        let lightCenter = UnitPoint(x: geometry.boardCenter.x / max(1, size.width),
                                    y: geometry.boardCenter.y / max(1, size.height))

        ZStack {
            // The wood rim, rounded: shaded darker toward its outer edge, with
            // a highlight along its crown.
            rim.fill(ImagePaint(image: Image("WoodTexture"), scale: 0.35))
            rim.stroke(Color.black.opacity(0.7), lineWidth: 5)
                .blur(radius: 2.5)
                .clipShape(rim)
            geometry.outline(grow: TableGeometry.leather + TableGeometry.wood * 0.5)
                .stroke(Color.white.opacity(0.35), lineWidth: 1.5)
                .blur(radius: 1)
            rim.stroke(Color.black.opacity(0.8), lineWidth: 1)

            // The felt: textured, lit from above the middle, darker at the edges.
            felt.fill(ImagePaint(image: Image("FeltTexture"), scale: 0.5))
            felt.fill(RadialGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.35)],
                                     center: lightCenter,
                                     startRadius: 0, endRadius: max(box.width, box.height) * 0.6))

            // The black leather ring, padded and raised above the felt: it
            // casts a soft shadow onto the felt and the wood (falling a little
            // toward the user), and catches a sheen along its top.
            leather.stroke(Color.black.opacity(0.55), lineWidth: 8)
                .blur(radius: 5)
                .offset(y: 2)
                .clipShape(rim)
            felt.stroke(Color.black.opacity(0.75), lineWidth: 10)
                .blur(radius: 5)
                .offset(y: 4)
                .clipShape(felt)
            ring.fill(LinearGradient(colors: [Color(white: 0.10), Color(white: 0.02)],
                                     startPoint: UnitPoint(x: 0.5, y: box.minY / max(1, size.height)),
                                     endPoint: UnitPoint(x: 0.5, y: box.maxY / max(1, size.height))),
                      style: FillStyle(eoFill: true))
            geometry.outline(grow: TableGeometry.leather * 0.55)
                .stroke(Color.white.opacity(0.12), lineWidth: 2)
        }
        .accessibilityHidden(true)
    }
}
