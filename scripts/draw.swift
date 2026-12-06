// Draws the app icon: the Ace of Spades and the Ace of Hearts on green felt,
// as a 1024x1024 PNG with no transparency. Xcode makes the smaller sizes.
//
// Usage, from the repository root:
//   swift scripts/draw.swift Holdem/Assets.xcassets/AppIcon.appiconset/AppIcon.png

import AppKit
import CoreGraphics

let size: CGFloat = 1024
let out = CommandLine.arguments[1]
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

// Felt background: a radial green gradient.
let felt = CGGradient(colorsSpace: cs, colors: [
    NSColor(srgbRed: 0.13, green: 0.55, blue: 0.30, alpha: 1).cgColor,
    NSColor(srgbRed: 0.03, green: 0.28, blue: 0.14, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(felt, startCenter: CGPoint(x: size/2, y: size*0.55), startRadius: 0,
                       endCenter: CGPoint(x: size/2, y: size/2), endRadius: size*0.75, options: .drawsAfterEndLocation)

let cardW: CGFloat = 430, cardH: CGFloat = 610, corner: CGFloat = 44

func draw(_ text: String, font: NSFont, color: NSColor, center: CGPoint) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let str = NSAttributedString(string: text, attributes: attrs)
    let b = str.size()
    str.draw(at: CGPoint(x: center.x - b.width/2, y: center.y - b.height/2))
}

func card(suit: String, color: NSColor, center: CGPoint, angle: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angle * .pi / 180)
    let rect = CGRect(x: -cardW/2, y: -cardH/2, width: cardW, height: cardH)
    let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(path); ctx.setStrokeColor(NSColor(white: 0.8, alpha: 1).cgColor); ctx.setLineWidth(4); ctx.strokePath()

    let indexFont = NSFont.systemFont(ofSize: 120, weight: .bold)
    let smallSuit = NSFont.systemFont(ofSize: 92)
    // Top-left index.
    draw("A", font: indexFont, color: color, center: CGPoint(x: rect.minX + 76, y: rect.maxY - 92))
    draw(suit, font: smallSuit, color: color, center: CGPoint(x: rect.minX + 76, y: rect.maxY - 196))
    // Bottom-right index, upside down.
    ctx.saveGState()
    ctx.rotate(by: .pi)
    draw("A", font: indexFont, color: color, center: CGPoint(x: rect.minX + 76, y: rect.maxY - 92))
    draw(suit, font: smallSuit, color: color, center: CGPoint(x: rect.minX + 76, y: rect.maxY - 196))
    ctx.restoreGState()
    // Big center pip.
    draw(suit, font: NSFont.systemFont(ofSize: 330), color: color, center: CGPoint(x: 0, y: -10))
    ctx.restoreGState()
}

let black = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1)
let red = NSColor(srgbRed: 0.84, green: 0.10, blue: 0.14, alpha: 1)
card(suit: "♠", color: black, center: CGPoint(x: size/2 - 120, y: size/2 + 10), angle: 11)
card(suit: "♥", color: red, center: CGPoint(x: size/2 + 120, y: size/2 - 10), angle: -11)

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
