import SwiftUI
import UIKit

/// Frames a chosen photo for the avatar: pinch to zoom and drag to move it
/// within a circle the shape of the avatar. **Choose** returns the square
/// around the circle as a new image.
struct AvatarCropView: View {
    let image: UIImage
    let onChoose: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    /// 1 fills the circle with the photo's shorter side.
    @State private var zoom: CGFloat = 1
    /// How far the photo's center is from the circle's center, in points.
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero
    @State private var diameter: CGFloat = 0

    static let maxZoom: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width, geometry.size.height) - 48
            let liveZoom = clampedZoom(zoom * pinch)
            let liveOffset = clampedOffset(offset + drag, zoom: liveZoom, diameter: diameter)
            let size = displayedSize(zoom: liveZoom, diameter: diameter)

            ZStack {
                Color.black
                Image(uiImage: image)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .offset(liveOffset)
                // Dim everything outside the circle.
                CircleHole(diameter: diameter)
                    .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
                Circle()
                    .strokeBorder(Color.white.opacity(0.9), lineWidth: 2)
                    .frame(width: diameter, height: diameter)
            }
            // The photo can be bigger than the screen: keep the layout to the
            // screen's size (so the circle stays centered) and clip the rest.
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in
                            zoom = clampedZoom(zoom * value.magnification)
                            offset = clampedOffset(offset, zoom: zoom, diameter: diameter)
                        },
                    DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            offset = clampedOffset(offset + value.translation, zoom: zoom, diameter: diameter)
                        }
                )
            )
            .onAppear { self.diameter = diameter }
            .onChange(of: diameter) { _, new in self.diameter = new }
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Move and scale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Choose") {
                    if let cropped = crop() { onChoose(cropped) }
                    dismiss()
                }
                .disabled(diameter <= 0)
            }
        }
    }

    // MARK: - Geometry

    /// Points per image point at zoom 1: the shorter side fills the circle.
    private func baseScale(diameter: CGFloat) -> CGFloat {
        diameter / max(1, min(image.size.width, image.size.height))
    }

    private func displayedSize(zoom: CGFloat, diameter: CGFloat) -> CGSize {
        let scale = baseScale(diameter: diameter) * zoom
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    private func clampedZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, 1), Self.maxZoom)
    }

    /// Keeps the photo covering the whole circle.
    private func clampedOffset(_ offset: CGSize, zoom: CGFloat, diameter: CGFloat) -> CGSize {
        let size = displayedSize(zoom: zoom, diameter: diameter)
        let maxX = max(0, (size.width - diameter) / 2)
        let maxY = max(0, (size.height - diameter) / 2)
        return CGSize(width: min(max(offset.width, -maxX), maxX),
                      height: min(max(offset.height, -maxY), maxY))
    }

    /// The square of the photo behind the circle, drawn as a new image (up
    /// to 1,024 pixels across, and at least 256 so the server accepts it).
    private func crop() -> UIImage? {
        guard diameter > 0 else { return nil }
        let cropRect = Self.cropRect(imageSize: image.size, diameter: diameter, zoom: zoom,
                                     offset: clampedOffset(offset, zoom: zoom, diameter: diameter))
        let side = cropRect.width

        let pixels = min(1024, max(256, side * image.scale))
        let factor = pixels / side
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format).image { _ in
            // `draw(in:)` applies the photo's orientation.
            image.draw(in: CGRect(x: -cropRect.minX * factor, y: -cropRect.minY * factor,
                                  width: image.size.width * factor, height: image.size.height * factor))
        }
    }

    /// The square of the photo behind the circle, in the photo's points.
    nonisolated static func cropRect(imageSize: CGSize, diameter: CGFloat, zoom: CGFloat,
                                     offset: CGSize) -> CGRect {
        let scale = diameter / max(1, min(imageSize.width, imageSize.height)) * zoom
        let side = diameter / scale
        let centerX = imageSize.width / 2 - offset.width / scale
        let centerY = imageSize.height / 2 - offset.height / scale
        return CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side)
    }

    /// Scales a photo down so its longer side is at most `maxSide` points,
    /// upright, so zooming and dragging stay smooth with big camera photos.
    static func prepared(_ image: UIImage, maxSide: CGFloat = 2048) -> UIImage {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// The whole area with a circular hole in the middle (filled even-odd).
nonisolated private struct CircleHole: Shape {
    let diameter: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addEllipse(in: CGRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2,
                                   width: diameter, height: diameter))
        return path
    }
}

private func + (lhs: CGSize, rhs: CGSize) -> CGSize {
    CGSize(width: lhs.width + rhs.width, height: lhs.height + rhs.height)
}
