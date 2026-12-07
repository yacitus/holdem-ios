#if DEBUG
import SwiftUI
import UIKit

// The avatar crop screen with a generated test photo, for checking its look
// without picking a photo. Debug builds only.
// - In Xcode: the #Preview below.
// - In the Simulator: launch with `-cropPreview`.

enum AvatarCropPreview {
    static var isLaunched: Bool { ProcessInfo.processInfo.arguments.contains("-cropPreview") }

    /// A 1600 x 1200 landscape photo: a gradient with a grid, and a target
    /// in the middle so centering is easy to see.
    static let samplePhoto: UIImage = {
        let size = CGSize(width: 1600, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [UIColor.systemTeal.cgColor, UIColor.systemPurple.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.35).setStroke()
            for x in stride(from: 0, through: size.width, by: 100) { cg.stroke(CGRect(x: x, y: 0, width: 0, height: size.height)) }
            for y in stride(from: 0, through: size.height, by: 100) { cg.stroke(CGRect(x: 0, y: y, width: size.width, height: 0)) }
            UIColor.white.setStroke()
            cg.setLineWidth(12)
            cg.strokeEllipse(in: CGRect(x: 650, y: 450, width: 300, height: 300))
            cg.strokeEllipse(in: CGRect(x: 760, y: 560, width: 80, height: 80))
        }
    }()
}

#Preview("Avatar crop") {
    NavigationStack {
        AvatarCropView(image: AvatarCropPreview.samplePhoto) { _ in }
    }
}
#endif
