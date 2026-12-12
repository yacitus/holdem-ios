// Draws the app's background in two steps:
//
// 1. A sharp scene: an imagined casino floor, seen from a standing person's
//    eye level through a long lens. Straight ahead, past blackjack, roulette,
//    and craps tables, is the arched entrance to a poker room, ringed with
//    white marquee lights. It's dark inside, but poker tables can be made
//    out. Slot machines line the far wall behind the tables, and the carpet
//    is a rich red with gold dice and card suits.
// 2. The background: the same scene, blurred slightly, as the background
//    of a portrait would be.
//
// Both are 1290 x 2796 JPEGs (portrait iPhone). Usage, from the repository root:
//   swift scripts/draw-background.swift art/CasinoScene.jpg \
//     Holdem/Assets.xcassets/CasinoBackground.imageset/CasinoBackground.jpg

import AppKit
import CoreImage

let width: CGFloat = 1290, height: CGFloat = 2796
let sceneOut = CommandLine.arguments[1]
let backgroundOut = CommandLine.arguments[2]
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

/// A deterministic pseudo-random sequence, so the image is the same every run.
var seed: UInt64 = 0x00C0_FFEE_CA51_0001
func random() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((seed >> 33) % 1_000_000) / 1_000_000
}

// MARK: - The camera

// A pinhole camera a little above eye level (2.6 m, as from a raised step,
// so the table tops show), looking straight down the aisle.
// World coordinates in meters: x to the right, h up from the floor, z away
// from the camera. The focal length is a little long, as a portrait lens's
// is, which compresses depth.
let focal: CGFloat = 1500
let eyeHeight: CGFloat = 2.6
let horizon: CGFloat = 1250          // the screen row at eye level, from the top
let centerX = width / 2

/// Where a world point lands on screen, as (x, y from the top).
func project(_ x: CGFloat, _ h: CGFloat, _ z: CGFloat) -> CGPoint {
    CGPoint(x: centerX + focal * x / z, y: horizon + focal * (eyeHeight - h) / z)
}
/// A world length at depth `z`, in pixels.
func size(_ meters: CGFloat, at z: CGFloat) -> CGFloat { focal * meters / z }
/// How much a horizontal surface at height `h` is squashed vertically at depth `z`.
func squash(_ h: CGFloat, at z: CGFloat) -> CGFloat { max(0.02, (eyeHeight - h) / z) }

let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                        bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

// Core Graphics' y axis points up; these take y measured from the top.
func cg(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
func cgRect(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: height - top - h, width: w, height: h)
}
/// An ellipse centered on `center` (from the top).
func ellipse(_ center: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    cgRect(center.x - w / 2, center.y - h / 2, w, h)
}
func glow(_ center: CGPoint, radius: CGFloat, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat) {
    let gradient = CGGradient(colorsSpace: space, colors: [color(r, g, b, alpha), color(r, g, b, 0)] as CFArray,
                              locations: [0, 1])!
    context.drawRadialGradient(gradient, startCenter: cg(center), startRadius: 0, endCenter: cg(center),
                               endRadius: radius, options: [])
}
/// A path moved and scaled by `transform`.
func transformed(_ path: CGPath, _ transform: CGAffineTransform) -> CGPath {
    var transform = transform
    return path.copy(using: &transform)!
}
/// Draws text centered on `center`, squashed vertically by `squashY`.
func drawText(_ text: String, font: NSFont, color textColor: NSColor, center: CGPoint, squashY: CGFloat = 1) {
    let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: textColor])
    let bounds = string.size()
    context.saveGState()
    context.translateBy(x: center.x, y: height - center.y)
    context.scaleBy(x: 1, y: squashY)
    string.draw(at: CGPoint(x: -bounds.width / 2, y: -bounds.height / 2))
    context.restoreGState()
}

let farWall: CGFloat = 17            // depth of the wall with the entrance
let ceiling: CGFloat = 6.5

// MARK: - Ceiling and far wall

let wallTop = project(0, ceiling, farWall).y
let wallBottom = project(0, 0, farWall).y
let ceilingGradient = CGGradient(colorsSpace: space, colors: [color(0.03, 0.02, 0.03), color(0.10, 0.06, 0.06)] as CFArray,
                                 locations: [0, 1])!
context.drawLinearGradient(ceilingGradient, start: cg(CGPoint(x: 0, y: 0)), end: cg(CGPoint(x: 0, y: wallTop)), options: [])
// The far wall: dark burgundy wood panels.
context.setFillColor(color(0.20, 0.07, 0.07))
context.fill(cgRect(0, wallTop, width, wallBottom - wallTop))
context.setStrokeColor(color(0.12, 0.04, 0.04))
context.setLineWidth(3)
for x in stride(from: -12.0, through: 12.0, by: 1.5) {
    let top = project(x, ceiling, farWall), bottom = project(x, 0, farWall)
    context.move(to: cg(top))
    context.addLine(to: cg(bottom))
}
context.strokePath()
// The floor at the back, under the slot machines (the patterned carpet in
// front is drawn later, over the slots' bases).
context.setFillColor(color(0.28, 0.03, 0.05))
context.fill(cgRect(0, wallBottom, width, height - wallBottom))
// A gold molding along the wall.
context.setFillColor(color(0.55, 0.40, 0.15))
context.fill(cgRect(0, project(0, 4.2, farWall).y, width, 6))

// Recessed ceiling lights, in rows down the room.
for z in stride(from: 4.8, through: farWall, by: 1.6) {
    for x in [-4.5, -1.5, 1.5, 4.5] as [CGFloat] {
        let p = project(x, ceiling, z)
        guard p.y > -20 else { continue }
        let r = size(0.12, at: z)
        glow(p, radius: r * 5, 1, 0.85, 0.6, 0.25)
        context.setFillColor(color(1, 0.95, 0.85))
        context.fillEllipse(in: ellipse(p, r * 2, r * 0.8))
    }
}

// MARK: - The poker room's entrance

let archHalf: CGFloat = 2.0          // half the opening's width
let archSpring: CGFloat = 2.8        // where the arch starts to curve
/// The opening's outline at depth `z`, inset by `inset` meters.
func archPath(z: CGFloat, inset: CGFloat = 0) -> CGPath {
    let path = CGMutablePath()
    let half = archHalf + inset
    path.move(to: cg(project(-half, 0, z)))
    path.addLine(to: cg(project(-half, archSpring, z)))
    let steps = 40
    for i in 0...steps {
        let angle = CGFloat.pi - CGFloat.pi * CGFloat(i) / CGFloat(steps)
        path.addLine(to: cg(project(half * cos(angle), archSpring + half * sin(angle), z)))
    }
    path.addLine(to: cg(project(half, 0, z)))
    path.closeSubpath()
    return path
}

// Inside: dark, with poker tables under dim lamps.
context.saveGState()
context.addPath(archPath(z: farWall))
context.clip()
let inside = CGGradient(colorsSpace: space, colors: [color(0.02, 0.02, 0.04), color(0.06, 0.04, 0.05)] as CFArray,
                        locations: [0, 1])!
context.drawLinearGradient(inside, start: cg(project(0, 5.5, farWall)), end: cg(project(0, 0, farWall)), options: [])
for (x, z) in [(-1.5, 20.0), (1.6, 21.5), (-0.1, 24.0), (2.5, 25.5), (-2.4, 26.5)] as [(CGFloat, CGFloat)] {
    let lamp = project(x, 2.4, z)
    glow(lamp, radius: size(2.0, at: z), 1, 0.8, 0.5, 0.7)
    let top = project(x, 0.78, z)
    let w = size(2.6, at: z), h = w * squash(0.78, at: z)
    context.setFillColor(color(0.18, 0.09, 0.05))                        // the rail
    context.fillEllipse(in: ellipse(top, w * 1.08, h * 1.15))
    context.setFillColor(color(0.10, 0.45, 0.21))                        // dim felt
    context.fillEllipse(in: ellipse(top, w, h))
    context.setFillColor(color(0.03, 0.02, 0.03))                        // the table's base
    context.fill(cgRect(top.x - w * 0.25, top.y, w * 0.5, size(0.78, at: z)))
    for i in 0..<6 {                                                     // chairs, in silhouette
        let a = CGFloat(i) / 6 * 2 * .pi
        let chair = project(x + 1.6 * cos(a), 0.9, z + 0.9 * sin(a))
        let cw = size(0.45, at: z)
        context.fill(ellipse(chair, cw, cw * 1.3))
    }
}
context.restoreGState()

// The frame: dark wood, with a gold edge.
let frame = CGMutablePath()
frame.addPath(archPath(z: farWall, inset: 0.55))
frame.addPath(archPath(z: farWall))
context.addPath(frame)
context.setFillColor(color(0.12, 0.05, 0.03))
context.fillPath(using: .evenOdd)
let edge = CGMutablePath()
edge.addPath(archPath(z: farWall, inset: 0.06))
context.addPath(edge)
context.saveGState()
// Clip off the bottom, so the edge has no line along the floor.
context.clip(to: cgRect(0, 0, width, project(0, 0.02, farWall).y))
context.addPath(archPath(z: farWall, inset: 0.06))
context.setStrokeColor(color(0.85, 0.65, 0.25))
context.setLineWidth(size(0.06, at: farWall))
context.strokePath()
context.restoreGState()

// Marquee bulbs around the arch, at different brightness (they flash).
func bulb(_ p: CGPoint, brightness: CGFloat) {
    let r = size(0.07, at: farWall)
    glow(p, radius: r * 5, 1, 1, 0.95, 0.35 * brightness)
    context.setFillColor(color(0.55 + 0.45 * brightness, 0.55 + 0.45 * brightness, 0.5 + 0.45 * brightness))
    context.fillEllipse(in: ellipse(p, r * 2, r * 2))
}
let ring = archHalf + 0.3
var bulbs: [CGPoint] = []
for h in stride(from: 0.25, to: archSpring, by: 0.3) {
    bulbs.append(project(-ring, h, farWall))
    bulbs.append(project(ring, h, farWall))
}
for i in 0...26 {
    let angle = CGFloat.pi - CGFloat.pi * CGFloat(i) / 26
    bulbs.append(project(ring * cos(angle), archSpring + ring * sin(angle), farWall))
}
for (i, p) in bulbs.enumerated() {
    // Every other bulb is mid-flash.
    bulb(p, brightness: i % 2 == 0 ? 1 : 0.35 + 0.3 * random())
}

// The sign.
let signCenter = project(0, archSpring + ring + 0.75, farWall)
context.setFillColor(color(0.06, 0.03, 0.03))
context.fill(cgRect(signCenter.x - size(2.6, at: farWall), signCenter.y - size(0.38, at: farWall),
                    size(5.2, at: farWall), size(0.76, at: farWall)))
glow(signCenter, radius: size(2.4, at: farWall), 1, 0.8, 0.4, 0.25)
drawText("POKER ROOM", font: NSFont.systemFont(ofSize: size(0.5, at: farWall), weight: .heavy),
         color: NSColor(srgbRed: 1.0, green: 0.82, blue: 0.40, alpha: 1), center: signCenter)

// MARK: - Slot machines along the far wall

func slotMachine(x: CGFloat, z: CGFloat, hue: Int) {
    let palettes: [(CGColor, CGColor)] = [
        (color(0.15, 0.55, 0.95), color(0.60, 0.85, 1.0)),
        (color(0.95, 0.25, 0.55), color(1.0, 0.70, 0.82)),
        (color(0.95, 0.65, 0.10), color(1.0, 0.92, 0.55)),
        (color(0.35, 0.85, 0.40), color(0.78, 1.0, 0.72)),
        (color(0.65, 0.30, 0.95), color(0.85, 0.72, 1.0)),
    ]
    let (trim, screen) = palettes[hue % palettes.count]
    let w: CGFloat = 0.7, h: CGFloat = 1.9
    let topLeft = project(x - w / 2, h, z)
    let pw = size(w, at: z), ph = size(h, at: z)
    context.setFillColor(color(0.07, 0.05, 0.06))
    context.fill(cgRect(topLeft.x, topLeft.y, pw, ph))
    context.setFillColor(trim)
    context.fill(cgRect(topLeft.x + pw * 0.08, topLeft.y + ph * 0.03, pw * 0.84, ph * 0.14))   // topper
    glow(CGPoint(x: topLeft.x + pw / 2, y: topLeft.y + ph * 0.4), radius: pw * 0.9,
         screen.components![0], screen.components![1], screen.components![2], 0.45)
    context.setFillColor(screen)
    context.fill(cgRect(topLeft.x + pw * 0.12, topLeft.y + ph * 0.24, pw * 0.76, ph * 0.30))  // screen
    context.setFillColor(trim)
    context.fill(cgRect(topLeft.x + pw * 0.12, topLeft.y + ph * 0.60, pw * 0.76, ph * 0.05))  // buttons
}
for (row, z) in [(0, 16.3), (1, 15.0)] as [(Int, CGFloat)] {
    for side in [-1.0, 1.0] as [CGFloat] {
        var i = 0
        for offset in stride(from: 3.0 + CGFloat(row) * 0.35, through: 9.0, by: 0.78) {
            slotMachine(x: side * offset, z: z, hue: i + row * 2 + (side < 0 ? 0 : 1))
            i += 1
        }
    }
}

// MARK: - The carpet

// Drawn over the floor in front of the slot machines; the slots' bases
// stand on it at the back.
let floorTop = project(0, 0, 14.6).y
context.saveGState()
context.clip(to: cgRect(0, floorTop, width, height - floorTop))
let carpet = CGGradient(colorsSpace: space, colors: [color(0.32, 0.03, 0.06), color(0.58, 0.06, 0.10)] as CFArray,
                        locations: [0, 1])!
context.drawLinearGradient(carpet, start: cg(CGPoint(x: 0, y: floorTop)), end: cg(CGPoint(x: 0, y: height)), options: [])

let gold = NSColor(srgbRed: 0.90, green: 0.70, blue: 0.25, alpha: 0.85)
/// A die seen on the floor: a rounded square with pips.
func die(_ center: CGPoint, side: CGFloat, squashY: CGFloat, pips: Int) {
    context.saveGState()
    context.translateBy(x: center.x, y: height - center.y)
    context.scaleBy(x: 1, y: squashY)
    let square = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
    context.addPath(CGPath(roundedRect: square, cornerWidth: side * 0.2, cornerHeight: side * 0.2, transform: nil))
    context.setStrokeColor(gold.cgColor)
    context.setLineWidth(max(1, side * 0.08))
    context.strokePath()
    let spots: [[CGPoint]] = [
        [], [CGPoint(x: 0, y: 0)], [CGPoint(x: -1, y: 1), CGPoint(x: 1, y: -1)],
        [CGPoint(x: -1, y: 1), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: -1)],
        [CGPoint(x: -1, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1)],
        [CGPoint(x: -1, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 0), CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1)],
        [CGPoint(x: -1, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1)],
    ]
    context.setFillColor(gold.cgColor)
    let pip = side * 0.16
    for spot in spots[pips] {
        context.fillEllipse(in: CGRect(x: spot.x * side * 0.27 - pip / 2, y: spot.y * side * 0.27 - pip / 2,
                                       width: pip, height: pip))
    }
    context.restoreGState()
}
let suits = ["♠", "♥", "♦", "♣"]
var motif = 0
for z in stride(from: 2.5, through: 14.6, by: 0.9) {
    // A staggered grid, so the motifs form diagonal rows.
    let shift: CGFloat = Int((z - 2.5) / 0.9) % 2 == 0 ? 0 : 0.6
    for x in stride(from: -14.0 + shift, through: 14.0, by: 1.2) {
        let p = project(x, 0, z)
        guard p.x > -80, p.x < width + 80 else { continue }
        let side = size(0.32, at: z)
        if motif % 3 == 0 {
            die(p, side: side, squashY: squash(0, at: z), pips: 1 + motif % 6)
        } else {
            drawText(suits[motif % 4], font: NSFont.systemFont(ofSize: side * 1.3), color: gold,
                     center: p, squashY: squash(0, at: z))
        }
        motif += 1
    }
}
// Shadow under the slot machines, where the carpet meets them.
context.setFillColor(color(0, 0, 0, 0.35))
context.fill(cgRect(0, floorTop, width, size(0.15, at: 14.6)))
context.restoreGState()

// MARK: - The gaming tables

// Every table is drawn from points in the room, projected by the camera, so
// its edges converge toward the far wall like everything else.

/// A shape lying flat at height `h`, from its outline's points (x, z) in meters.
func flatPath(_ points: [(CGFloat, CGFloat)], h: CGFloat) -> CGPath {
    let path = CGMutablePath()
    for (i, point) in points.enumerated() {
        let p = cg(project(point.0, h, point.1))
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    return path
}
/// An ellipse's outline on the floor plan: center (x, z), half-sizes rx and rz.
func ellipsePoints(_ x: CGFloat, _ z: CGFloat, _ rx: CGFloat, _ rz: CGFloat,
                   from a0: CGFloat = 0, to a1: CGFloat = 2 * .pi, steps: Int = 48) -> [(CGFloat, CGFloat)] {
    (0...steps).map { i in
        let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
        return (x + rx * cos(a), z + rz * sin(a))
    }
}
/// A rounded rectangle's outline on the floor plan.
func roundedRectPoints(_ x: CGFloat, _ z: CGFloat, halfW: CGFloat, halfD: CGFloat, r: CGFloat) -> [(CGFloat, CGFloat)] {
    var points: [(CGFloat, CGFloat)] = []
    let corners: [(CGFloat, CGFloat, CGFloat)] = [
        (x + halfW - r, z - halfD + r, -.pi / 2), (x + halfW - r, z + halfD - r, 0),
        (x - halfW + r, z + halfD - r, .pi / 2), (x - halfW + r, z - halfD + r, .pi),
    ]
    for (cx, cz, start) in corners {
        for i in 0...8 {
            let a = start + .pi / 2 * CGFloat(i) / 8
            points.append((cx + r * cos(a), cz + r * sin(a)))
        }
    }
    return points
}
func fill(_ path: CGPath, _ fillColor: CGColor) {
    context.addPath(path)
    context.setFillColor(fillColor)
    context.fillPath()
}
/// Fills a path with a vertical gradient, top color to bottom color.
func fillGradient(_ path: CGPath, top: CGColor, bottom: CGColor) {
    let box = path.boundingBox
    context.saveGState()
    context.addPath(path)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.maxY),
                               end: CGPoint(x: box.midX, y: box.minY), options: [])
    context.restoreGState()
}

/// A lamp's pool of light over a table.
func lamp(x: CGFloat, z: CGFloat) {
    glow(project(x, 2.7, z), radius: size(1.6, at: z), 1, 0.85, 0.55, 0.28)
}

/// A table's apron: the side facing the camera, from the top's front edge
/// down to the floor.
func apron(_ outline: [(CGFloat, CGFloat)], h: CGFloat) {
    // The front half of the outline: the points nearer than its middle.
    let midZ = outline.map(\.1).reduce(0, +) / CGFloat(outline.count)
    let front = outline.filter { $0.1 <= midZ }.sorted { $0.0 < $1.0 }
    guard front.count > 1 else { return }
    let path = CGMutablePath()
    path.move(to: cg(project(front[0].0, h, front[0].1)))
    for point in front.dropFirst() { path.addLine(to: cg(project(point.0, h, point.1))) }
    // Down to the base, set in from the edge.
    let inset: CGFloat = 0.25
    let baseL = front.first!, baseR = front.last!
    path.addLine(to: cg(project(baseR.0 - inset, 0, baseR.1 + inset)))
    path.addLine(to: cg(project(baseL.0 + inset, 0, baseL.1 + inset)))
    path.closeSubpath()
    fillGradient(path, top: color(0.16, 0.08, 0.04), bottom: color(0.05, 0.02, 0.01))
}

/// A bar stool with a low back, at (x, z), facing away from the camera
/// toward its table: chrome pole and footrest, weighted base, and a padded
/// seat and back in rich brown leather.
func stool(x: CGFloat, z: CGFloat) {
    let seatH: CGFloat = 0.76, seatR: CGFloat = 0.21
    // The base, with a soft shadow on the carpet.
    fill(flatPath(ellipsePoints(x, z, 0.32, 0.32), h: 0), color(0, 0, 0, 0.35))
    fillGradient(flatPath(ellipsePoints(x, z, 0.22, 0.22), h: 0.02), top: color(0.55, 0.55, 0.58), bottom: color(0.15, 0.15, 0.17))
    // The pole: chrome, lit from the left.
    let poleW = max(2, size(0.05, at: z))
    let poleTop = project(x, seatH - 0.06, z), poleBottom = project(x, 0.02, z)
    let pole = CGRect(x: poleTop.x - poleW / 2, y: height - poleBottom.y, width: poleW, height: poleBottom.y - poleTop.y)
    context.saveGState()
    context.clip(to: pole)
    let chrome = CGGradient(colorsSpace: space, colors: [color(0.35, 0.35, 0.38), color(0.95, 0.95, 0.97), color(0.45, 0.45, 0.48),
                                                         color(0.18, 0.18, 0.20)] as CFArray, locations: [0, 0.3, 0.6, 1])!
    context.drawLinearGradient(chrome, start: CGPoint(x: pole.minX, y: 0), end: CGPoint(x: pole.maxX, y: 0), options: [])
    context.restoreGState()
    // The footrest ring.
    let ring = flatPath(ellipsePoints(x, z, 0.19, 0.19), h: 0.32)
    context.addPath(ring)
    context.setStrokeColor(color(0.80, 0.80, 0.83))
    context.setLineWidth(max(1, size(0.022, at: z)))
    context.strokePath()
    // The seat cushion: its side, then its top.
    let top = ellipsePoints(x, z, seatR, seatR)
    let side = CGMutablePath()
    side.addPath(flatPath(top, h: seatH))
    side.addPath(flatPath(top, h: seatH - 0.07))
    let band = CGMutablePath()
    let front = top.filter { $0.1 <= z }.sorted { $0.0 < $1.0 }
    band.move(to: cg(project(front[0].0, seatH, front[0].1)))
    for p in front.dropFirst() { band.addLine(to: cg(project(p.0, seatH, p.1))) }
    for p in front.reversed() { band.addLine(to: cg(project(p.0, seatH - 0.07, p.1))) }
    band.closeSubpath()
    fillGradient(band, top: color(0.36, 0.18, 0.08), bottom: color(0.16, 0.07, 0.03))
    let cushion = flatPath(top, h: seatH)
    let box = cushion.boundingBox
    context.saveGState()
    context.addPath(cushion)
    context.clip()
    let leather = CGGradient(colorsSpace: space, colors: [color(0.62, 0.36, 0.18), color(0.42, 0.21, 0.09), color(0.25, 0.11, 0.04)] as CFArray,
                             locations: [0, 0.55, 1])!
    context.drawRadialGradient(leather, startCenter: CGPoint(x: box.minX + box.width * 0.35, y: box.maxY - box.height * 0.3),
                               startRadius: 0, endCenter: CGPoint(x: box.midX, y: box.midY), endRadius: box.width * 0.7,
                               options: [.drawsAfterEndLocation])
    context.restoreGState()
    // The low back: a padded panel on the near side, curving around the seat.
    let backPoints = ellipsePoints(x, z, seatR + 0.01, seatR + 0.01, from: 1.15 * .pi, to: 1.85 * .pi, steps: 16)
    let back = CGMutablePath()
    back.move(to: cg(project(backPoints[0].0, seatH, backPoints[0].1)))
    for p in backPoints.dropFirst() { back.addLine(to: cg(project(p.0, seatH, p.1))) }
    for p in backPoints.reversed() { back.addLine(to: cg(project(p.0, seatH + 0.26, p.1))) }
    back.closeSubpath()
    fillGradient(back, top: color(0.52, 0.28, 0.12), bottom: color(0.26, 0.12, 0.05))
    // Stitched piping along the back's top edge.
    let piping = CGMutablePath()
    piping.move(to: cg(project(backPoints[0].0, seatH + 0.25, backPoints[0].1)))
    for p in backPoints.dropFirst() { piping.addLine(to: cg(project(p.0, seatH + 0.25, p.1))) }
    context.addPath(piping)
    context.setStrokeColor(color(0.72, 0.48, 0.26))
    context.setLineWidth(max(1, size(0.012, at: z)))
    context.strokePath()
}

func blackjack(x: CGFloat, z: CGFloat) {
    lamp(x: x, z: z)
    let h: CGFloat = 0.8
    // A half-moon: the round side toward the players (the camera), the
    // dealer's straight side at the back.
    let rail = ellipsePoints(x, z, 1.32, 0.95, from: .pi, to: 2 * .pi)
    let felt = ellipsePoints(x, z, 1.18, 0.83, from: .pi, to: 2 * .pi)
    apron(rail, h: h)
    fill(flatPath(rail, h: h), color(0.30, 0.15, 0.06))
    fillGradient(flatPath(felt, h: h + 0.005), top: color(0.06, 0.38, 0.19), bottom: color(0.10, 0.50, 0.25))
    // The printed arc, and the betting circles.
    let arc = CGMutablePath()
    let arcPoints = ellipsePoints(x, z, 0.78, 0.55, from: 1.12 * .pi, to: 1.88 * .pi, steps: 24)
    arc.move(to: cg(project(arcPoints[0].0, h, arcPoints[0].1)))
    for p in arcPoints.dropFirst() { arc.addLine(to: cg(project(p.0, h, p.1))) }
    context.addPath(arc)
    context.setStrokeColor(color(1, 1, 0.9, 0.75))
    context.setLineWidth(max(1, size(0.025, at: z)))
    context.strokePath()
    for i in 0..<5 {
        let a = .pi * (1.15 + 0.7 * CGFloat(i) / 4)
        context.addPath(flatPath(ellipsePoints(x + 0.98 * cos(a), z + 0.68 * sin(a), 0.08, 0.08), h: h))
        context.strokePath()
    }
    // The dealer's chip tray at the back.
    fill(flatPath([(x - 0.35, z - 0.05), (x + 0.35, z - 0.05), (x + 0.35, z + 0.1), (x - 0.35, z + 0.1)], h: h + 0.01),
         color(0.75, 0.18, 0.18))
    for i in 0..<5 {
        let a = .pi * (1.15 + 0.7 * CGFloat(i) / 4)
        stool(x: x + 1.65 * cos(a), z: z + 1.2 * sin(a))
    }
}

func roulette(x: CGFloat, z: CGFloat) {
    lamp(x: x, z: z)
    let h: CGFloat = 0.8
    let halfW: CGFloat = 1.45, halfD: CGFloat = 0.6
    let rail = roundedRectPoints(x, z, halfW: halfW + 0.08, halfD: halfD + 0.08, r: 0.18)
    apron(rail, h: h)
    fill(flatPath(rail, h: h), color(0.30, 0.15, 0.06))
    fillGradient(flatPath(roundedRectPoints(x, z, halfW: halfW, halfD: halfD, r: 0.12), h: h + 0.005),
                 top: color(0.06, 0.38, 0.19), bottom: color(0.10, 0.50, 0.25))
    // The betting layout: 12 columns of 3 numbers, red and black, on the
    // right two-thirds.
    let left = x - 0.45, right = x + halfW - 0.12
    let near = z - halfD + 0.12, far = z + halfD - 0.12
    let cols = 12, rows = 3
    let cw = (right - left) / CGFloat(cols), rd = (far - near) / CGFloat(rows)
    for c in 0..<cols {
        for r in 0..<rows {
            let x0 = left + CGFloat(c) * cw, z0 = near + CGFloat(r) * rd
            let cell = flatPath([(x0, z0), (x0 + cw, z0), (x0 + cw, z0 + rd), (x0, z0 + rd)], h: h + 0.008)
            fill(cell, (c + r) % 2 == 0 ? color(0.78, 0.10, 0.12) : color(0.07, 0.07, 0.07))
            context.addPath(cell)
            context.setStrokeColor(color(1, 1, 0.92, 0.8))
            context.setLineWidth(max(0.6, size(0.01, at: z)))
            context.strokePath()
        }
    }
    // The wheel, at the left end: a wooden bowl with red and black pockets.
    let wx = x - 0.95, wz = z
    fill(flatPath(ellipsePoints(wx, wz, 0.45, 0.45), h: h + 0.01), color(0.34, 0.17, 0.07))
    for i in 0..<36 {
        let a0 = CGFloat(i) / 36 * 2 * .pi, a1 = CGFloat(i + 1) / 36 * 2 * .pi
        let outer = ellipsePoints(wx, wz, 0.36, 0.36, from: a0, to: a1, steps: 2)
        let inner = ellipsePoints(wx, wz, 0.27, 0.27, from: a0, to: a1, steps: 2).reversed()
        fill(flatPath(outer + inner, h: h + 0.02), i % 2 == 0 ? color(0.78, 0.10, 0.12) : color(0.07, 0.07, 0.07))
    }
    fill(flatPath(ellipsePoints(wx, wz, 0.27, 0.27), h: h + 0.02), color(0.45, 0.25, 0.10))
    fill(flatPath(ellipsePoints(wx, wz, 0.07, 0.07), h: h + 0.03), color(0.85, 0.65, 0.25))
    for i in 0..<4 {
        stool(x: x - 0.6 + 0.65 * CGFloat(i), z: z - halfD - 0.55)
    }
}

func craps(x: CGFloat, z: CGFloat) {
    lamp(x: x - 0.9, z: z)
    lamp(x: x + 0.9, z: z)
    let h: CGFloat = 0.9
    let halfW: CGFloat = 1.9, halfD: CGFloat = 0.72
    let rail = roundedRectPoints(x, z, halfW: halfW + 0.12, halfD: halfD + 0.12, r: 0.55)
    apron(rail, h: h)
    fill(flatPath(rail, h: h), color(0.28, 0.13, 0.05))
    fillGradient(flatPath(roundedRectPoints(x, z, halfW: halfW, halfD: halfD, r: 0.45), h: h - 0.12),
                 top: color(0.06, 0.38, 0.19), bottom: color(0.10, 0.50, 0.25))
    // The pass line and the place-bet boxes, in white.
    context.setStrokeColor(color(1, 1, 0.95, 0.75))
    context.setLineWidth(max(1, size(0.025, at: z)))
    context.addPath(flatPath(roundedRectPoints(x, z, halfW: halfW - 0.2, halfD: halfD - 0.15, r: 0.35), h: h - 0.11))
    context.strokePath()
    for i in 0..<6 {
        let bx = x - 0.9 + 0.3 * CGFloat(i)
        context.addPath(flatPath([(bx, z + 0.05), (bx + 0.26, z + 0.05), (bx + 0.26, z + 0.35), (bx, z + 0.35)], h: h - 0.11))
        context.strokePath()
    }
    for i in 0..<5 {
        stool(x: x - 1.4 + 0.7 * CGFloat(i), z: z - halfD - 0.6)
    }
}

// Back to front, so nearer tables cover farther ones. The nearest two are
// close and off to the sides, partly out of the picture.
roulette(x: -3.1, z: 13.0)
craps(x: 3.4, z: 12.5)
craps(x: -3.1, z: 9.0)
blackjack(x: 3.0, z: 8.5)
blackjack(x: -2.3, z: 4.6)
roulette(x: 2.4, z: 4.2)

// MARK: - Save the sharp scene, then blur it

let sharp = context.makeImage()!
func saveJPEG(_ image: CGImage, to path: String, quality: CGFloat) {
    let directory = (path as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .jpeg, properties: [.compressionFactor: quality])!
        .write(to: URL(fileURLWithPath: path))
}
saveJPEG(sharp, to: sceneOut, quality: 0.9)

// A slight blur, as the background of a portrait.
let input = CIImage(cgImage: sharp)
let blurred = input.clampedToExtent()
    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 9])
    .cropped(to: input.extent)
let ciContext = CIContext(options: [.workingColorSpace: space])
saveJPEG(ciContext.createCGImage(blurred, from: input.extent)!, to: backgroundOut, quality: 0.85)
