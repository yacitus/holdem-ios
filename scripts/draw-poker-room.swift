// Draws the game screen's images:
//
// 1. A sharp scene: inside an imagined poker room, from a standing
//    person's eye level. The carpet is the same as the casino floor's
//    (scripts/draw-background.swift): rich red with gold dice and card
//    suits. The walls are plain and windowless, except for a few dimly lit
//    doorways.
// 2. The game screen's background: that scene, blurred.
// 3. Two small tiles for drawing the table: green felt with a subtle
//    texture, and a rich woodgrain for the rim.
//
// Usage, from the repository root:
//   swift scripts/draw-poker-room.swift art/PokerRoomScene.jpg Holdem/Assets.xcassets

import AppKit
import CoreImage

let sceneOut = CommandLine.arguments[1]
let assets = CommandLine.arguments[2]
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

/// A deterministic pseudo-random sequence, so the images are the same every run.
var seed: UInt64 = 0x0090_CE85_0000_0001
func random() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((seed >> 33) % 1_000_000) / 1_000_000
}

func makeContext(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func save(_ image: CGImage, to path: String, jpeg: Bool, quality: CGFloat = 0.88) {
    try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                             withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(cgImage: image)
    let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: quality])!
                    : rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: path))
}

/// Writes an image set's Contents.json for one file.
func imageSet(_ name: String, file: String) -> String {
    let directory = "\(assets)/\(name).imageset"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let contents = """
    {
      "images" : [
        {
          "filename" : "\(file)",
          "idiom" : "universal"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
    try! contents.write(toFile: "\(directory)/Contents.json", atomically: true, encoding: .utf8)
    return "\(directory)/\(file)"
}

// MARK: - The poker room

let width: CGFloat = 1290, height: CGFloat = 2796
let context = makeContext(Int(width), Int(height))
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

// The same camera model as the casino scene: world meters, x right, h up,
// z away from the camera.
let focal: CGFloat = 1500
let eyeHeight: CGFloat = 1.7
// The screen row at eye level, from the top: high, so the far edge of the
// carpet (where it meets the back wall) is just below the far edge of the
// game table, which is drawn over it.
let horizon: CGFloat = 330
let centerX = width / 2

func project(_ x: CGFloat, _ h: CGFloat, _ z: CGFloat) -> CGPoint {
    CGPoint(x: centerX + focal * x / z, y: horizon + focal * (eyeHeight - h) / z)
}
func size(_ meters: CGFloat, at z: CGFloat) -> CGFloat { focal * meters / z }
func cg(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
func cgRect(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: height - top - h, width: w, height: h)
}
func glow(_ center: CGPoint, radius: CGFloat, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat) {
    let gradient = CGGradient(colorsSpace: space, colors: [color(r, g, b, alpha), color(r, g, b, 0)] as CFArray,
                              locations: [0, 1])!
    context.drawRadialGradient(gradient, startCenter: cg(center), startRadius: 0, endCenter: cg(center),
                               endRadius: radius, options: [])
}
/// A quadrilateral from four world points (x, h, z).
func quad(_ points: [(CGFloat, CGFloat, CGFloat)]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points.map { cg(project($0.0, $0.1, $0.2)) })
    path.closeSubpath()
    return path
}
func fillGradient(_ path: CGPath, top: CGColor, bottom: CGColor) {
    let box = path.boundingBox
    context.saveGState()
    context.addPath(path)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY),
                               options: [])
    context.restoreGState()
}

// The room: a back wall 9 m away, side walls 3.6 m to each side, 4 m ceiling.
let back: CGFloat = 9, sideX: CGFloat = 3.6, ceilingH: CGFloat = 4

// Ceiling: dark.
context.setFillColor(color(0.03, 0.02, 0.025))
context.fill(cgRect(0, 0, width, height))
// Side walls (from the camera to the back wall), then the back wall: plain,
// a deep charcoal-burgundy, a little lighter toward the floor.
let wallTop = color(0.10, 0.06, 0.06), wallBottom = color(0.17, 0.09, 0.08)
for side in [-1.0, 1.0] as [CGFloat] {
    fillGradient(quad([(side * sideX, ceilingH, 0.6), (side * sideX, ceilingH, back),
                       (side * sideX, 0, back), (side * sideX, 0, 0.6)]), top: wallTop, bottom: wallBottom)
}
fillGradient(quad([(-sideX, ceilingH, back), (sideX, ceilingH, back), (sideX, 0, back), (-sideX, 0, back)]),
             top: wallTop, bottom: wallBottom)

// The carpet: the casino floor's, rich red with gold dice and card suits.
let floor = quad([(-sideX, 0, 0.6), (sideX, 0, 0.6), (sideX, 0, back), (-sideX, 0, back)])
context.saveGState()
context.addPath(floor)
context.clip()
let carpetTop = project(0, 0, back).y
let carpet = CGGradient(colorsSpace: space, colors: [color(0.32, 0.03, 0.06), color(0.58, 0.06, 0.10)] as CFArray,
                        locations: [0, 1])!
context.drawLinearGradient(carpet, start: cg(CGPoint(x: 0, y: carpetTop)), end: cg(CGPoint(x: 0, y: height)), options: [])
let gold = NSColor(srgbRed: 0.90, green: 0.70, blue: 0.25, alpha: 0.85)
/// Draws `body` flat on the floor at (x, z), in perspective: inside `body`,
/// units are meters on the floor, x to the right and y away from the camera.
/// (The projection is linearized around the motif's center, which is close
/// enough for something this small.)
func onFloor(_ x: CGFloat, _ z: CGFloat, _ body: () -> Void) {
    let p = cg(project(x, 0, z))
    context.saveGState()
    context.concatenate(CGAffineTransform(a: focal / z, b: 0,
                                          c: -focal * x / (z * z), d: focal * eyeHeight / (z * z),
                                          tx: p.x, ty: p.y))
    body()
    context.restoreGState()
}
/// A die on the floor, `side` meters across: a rounded square with pips (as
/// in the casino scene).
func die(side: CGFloat, pips: Int) {
    let square = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
    context.addPath(CGPath(roundedRect: square, cornerWidth: side * 0.2, cornerHeight: side * 0.2, transform: nil))
    context.setStrokeColor(gold.cgColor)
    context.setLineWidth(side * 0.08)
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
}
/// A card suit on the floor, `side` meters tall.
func suit(_ text: String, side: CGFloat) {
    // Laid out at a normal font size, then scaled down to meters.
    let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 100),
                                                               .foregroundColor: gold])
    let bounds = string.size()
    let scale = side * 1.3 / 100
    context.scaleBy(x: scale, y: scale)
    string.draw(at: CGPoint(x: -bounds.width / 2, y: -bounds.height / 2))
}
let suits = ["♠", "♥", "♦", "♣"]
var motif = 0
let rowStep: CGFloat = 0.5, columnStep: CGFloat = 0.65
for z in stride(from: rowStep, through: back, by: rowStep) {
    // A staggered grid, so the motifs form diagonal rows.
    let shift: CGFloat = Int((z - rowStep) / rowStep) % 2 == 0 ? 0 : columnStep / 2
    for x in stride(from: -sideX + shift, through: sideX, by: columnStep) {
        let p = project(x, 0, z)
        guard p.x > -80, p.x < width + 80, p.y < height + 200 else { continue }
        let side: CGFloat = 0.13
        onFloor(x, z) {
            if motif % 3 == 0 {
                die(side: side, pips: 1 + motif % 6)
            } else {
                suit(suits[motif % 4], side: side)
            }
        }
        motif += 1
    }
}
// Darker where the floor meets the walls.
context.setFillColor(color(0, 0, 0, 0.3))
context.fill(cgRect(0, carpetTop, width, size(0.12, at: back)))
context.restoreGState()

// A few dimly lit doorways: two in the back wall, one in each side wall.
/// A doorway's opening, dim warm light inside, and the light spilling onto the carpet.
func doorway(_ corners: [(CGFloat, CGFloat, CGFloat)], spill: [(CGFloat, CGFloat, CGFloat)], lightAt: CGPoint, radius: CGFloat) {
    // A dark frame around the opening.
    let opening = quad(corners)
    context.addPath(opening)
    context.setStrokeColor(color(0.05, 0.03, 0.03))
    context.setLineWidth(10)
    context.strokePath()
    fillGradient(opening, top: color(0.08, 0.05, 0.04), bottom: color(0.17, 0.11, 0.07))
    context.saveGState()
    context.addPath(opening)
    context.clip()
    glow(lightAt, radius: radius, 1, 0.72, 0.42, 0.22)
    context.restoreGState()
    // Light spilling onto the carpet in front of it.
    context.saveGState()
    context.addPath(quad(spill))
    context.clip()
    glow(cg(cg(project(spill[0].0 / 2 + spill[1].0 / 2, 0, (spill[0].2 + spill[3].2) / 2))), radius: radius * 0.9,
         1, 0.7, 0.4, 0.10)
    context.restoreGState()
}
for x in [-1.9, 2.0] as [CGFloat] {
    doorway([(x - 0.55, 2.2, back), (x + 0.55, 2.2, back), (x + 0.55, 0, back), (x - 0.55, 0, back)],
            spill: [(x - 0.7, 0, back - 1.6), (x + 0.7, 0, back - 1.6), (x + 0.55, 0, back), (x - 0.55, 0, back)],
            lightAt: project(x, 1.4, back), radius: size(1.2, at: back))
}
doorway([(-sideX, 2.2, 7.2), (-sideX, 2.2, 8.2), (-sideX, 0, 8.2), (-sideX, 0, 7.2)],
        spill: [(-sideX + 1.2, 0, 7.2), (-sideX + 1.2, 0, 8.2), (-sideX, 0, 8.2), (-sideX, 0, 7.2)],
        lightAt: project(-sideX, 1.3, 7.7), radius: size(1.1, at: 7.7))

// Soft pools of light from the ceiling over where the tables are.
for (x, z) in [(-2.5, 4.0), (2.5, 4.5), (0, 6.5)] as [(CGFloat, CGFloat)] {
    glow(project(x, 0, z), radius: size(2.2, at: z), 1, 0.8, 0.55, 0.12)
}

let sharp = context.makeImage()!
save(sharp, to: sceneOut, jpeg: true, quality: 0.9)

// The background: blurred, a little more than the casino's, since the table
// sits right on top of it.
let input = CIImage(cgImage: sharp)
let blurred = input.clampedToExtent()
    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 14])
    .cropped(to: input.extent)
let ciContext = CIContext(options: [.workingColorSpace: space])
save(ciContext.createCGImage(blurred, from: input.extent)!,
     to: imageSet("PokerRoomBackground", file: "PokerRoomBackground.jpg"), jpeg: true, quality: 0.85)

// MARK: - Table textures (tiles, repeated over the table)

// Felt: green, with a subtle fibrous noise.
let tile = 256
let felt = makeContext(tile, tile)
felt.setFillColor(color(0.05, 0.42, 0.20))
felt.fill(CGRect(x: 0, y: 0, width: tile, height: tile))
for _ in 0..<5200 {
    // Short fibers, lighter or darker, wrapping at the edges so the tile repeats.
    let x = random() * CGFloat(tile), y = random() * CGFloat(tile)
    let angle = random() * .pi
    let length = 2 + random() * 4
    let light = random() > 0.5
    felt.setStrokeColor(light ? color(0.25, 0.65, 0.35, 0.10) : color(0, 0.12, 0.04, 0.12))
    felt.setLineWidth(0.8)
    for dx in [-CGFloat(tile), 0, CGFloat(tile)] {
        for dy in [-CGFloat(tile), 0, CGFloat(tile)] {
            felt.move(to: CGPoint(x: x + dx, y: y + dy))
            felt.addLine(to: CGPoint(x: x + dx + cos(angle) * length, y: y + dy + sin(angle) * length))
        }
    }
    felt.strokePath()
}
save(felt.makeImage()!, to: imageSet("FeltTexture", file: "FeltTexture.png"), jpeg: false)

// Wood: a rich reddish brown, with grain lines running along the tile.
let wood = makeContext(tile, tile)
let woodGradient = CGGradient(colorsSpace: space, colors: [color(0.40, 0.18, 0.08), color(0.52, 0.25, 0.11), color(0.38, 0.17, 0.07)] as CFArray,
                              locations: [0, 0.5, 1])!
wood.drawLinearGradient(woodGradient, start: .zero, end: CGPoint(x: 0, y: tile), options: [])
for _ in 0..<70 {
    // A grain line: a gentle wave across the tile, which starts and ends at
    // the same height so the tile repeats.
    let y0 = random() * CGFloat(tile)
    let amplitude = 1 + random() * 4
    let waves = CGFloat(1 + Int(random() * 3))
    let phase = random() * 2 * .pi
    let dark = random() > 0.35
    wood.setStrokeColor(dark ? color(0.18, 0.07, 0.02, 0.35 + 0.3 * random()) : color(0.70, 0.40, 0.18, 0.25))
    wood.setLineWidth(0.6 + random() * 1.6)
    for dy in [-CGFloat(tile), 0, CGFloat(tile)] {
        wood.move(to: CGPoint(x: 0, y: y0 + dy + amplitude * sin(phase)))
        for x in stride(from: 0, through: CGFloat(tile), by: 4) {
            wood.addLine(to: CGPoint(x: x, y: y0 + dy + amplitude * sin(phase + waves * 2 * .pi * x / CGFloat(tile))))
        }
    }
    wood.strokePath()
}
save(wood.makeImage()!, to: imageSet("WoodTexture", file: "WoodTexture.png"), jpeg: false)
