// Draws the Tarn icon in the YBZ Design System: a white peak over a still lake, its reflection
// in grey, parted by a single ripple. A flat black body on Apple's macOS icon grid (an 824 pt
// body centred on a 1024 pt canvas). Black, white and greys only; no gradients or shadows.
//
// Every size is drawn on its own rather than scaled down: at 64 px and below the fine details
// go, and the waterline lands on whole pixels, so the peak stays crisp in the menus and Finder.
//
//   swift scripts/make-icon.swift <folder>   # writes <pixels>.png for every icon size
import AppKit

let reflectionGray: CGFloat = 0x6e / 255        // icon-inactive
let smallReflectionGray: CGFloat = 0x8e / 255   // icon-inactive (light), so it still reads when tiny
let edgeGray: CGFloat = 0x2a / 255              // border-input

func gray(_ value: CGFloat) -> CGColor { CGColor(srgbRed: value, green: value, blue: value, alpha: 1) }

func polygon(_ points: [CGPoint], radii: [CGFloat]) -> CGPath {
    let path = CGMutablePath()
    let count = points.count
    let last = points[count - 1], first = points[0]
    path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
    for index in 0..<count {
        path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % count], radius: radii[index])
    }
    path.closeSubpath()
    return path
}

func draw(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    // Draw in top-down coordinates so the numbers read like the picture.
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    let pixel = 1 / scale
    let small = pixels <= 64
    func snap(_ value: CGFloat) -> CGFloat { (value / pixel).rounded() * pixel }

    // Body, on whole pixels at small sizes.
    let inset = small ? snap(100) : 100
    let body = CGRect(x: inset, y: inset, width: 1024 - 2 * inset, height: 1024 - 2 * inset)
    let radius = body.width * 185 / 824
    let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
    context.addPath(bodyPath)
    context.setFillColor(gray(0))
    context.fillPath()
    if !small {
        // A hairline so the black body holds on dark wallpapers.
        context.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: radius - 2,
                               cornerHeight: radius - 2, transform: nil))
        context.setStrokeColor(gray(edgeGray))
        context.setLineWidth(4)
        context.strokePath()
    }

    // The waterline: a black gap between the peak and its reflection.
    let gap = small ? max(pixel, snap(24)) : 24
    let shore = small ? snap(552) : 552
    let summit = small ? snap(240) : 236
    let left = small ? snap(196) : 196
    let corner: CGFloat = small ? 0 : 12
    let peak = polygon(
        [CGPoint(x: left, y: shore), CGPoint(x: 512, y: summit), CGPoint(x: 1024 - left, y: shore)],
        radii: [corner, small ? 0 : 22, corner])
    context.addPath(peak)
    context.setFillColor(gray(1))
    context.fillPath()

    // Its reflection: the same shape mirrored and a little shorter, as a low viewpoint shows it.
    // At 16 px it's shorter still, to keep clear of the body's edge.
    let depth: CGFloat = pixels <= 16 ? 0.6 : 0.78
    var mirror = CGAffineTransform(a: 1, b: 0, c: 0, d: -depth, tx: 0, ty: shore + gap + shore * depth)
    context.addPath(peak.copy(using: &mirror)!)
    context.setFillColor(gray(small ? smallReflectionGray : reflectionGray))
    context.fillPath()

    // One ripple parts the reflection, as wide as the waterline. Too fine to read at 16 and 32 px.
    if pixels > 32 {
        let y: CGFloat = 686
        let half: CGFloat = 232
        let swell: CGFloat = 48
        let ripple = CGMutablePath()
        ripple.move(to: CGPoint(x: 512 - half, y: y))
        for (start, lift) in [(512 - half, -swell), (512, swell)] {
            ripple.addCurve(to: CGPoint(x: start + half, y: y),
                            control1: CGPoint(x: start + half * 0.36, y: y + lift),
                            control2: CGPoint(x: start + half * 0.64, y: y + lift))
        }
        context.addPath(ripple)
        context.setLineWidth(gap)
        context.setStrokeColor(gray(0))
        context.strokePath()
    }
    return context.makeImage()!
}

guard let folder = CommandLine.arguments.dropFirst().first else { fatalError("usage: make-icon.swift <folder>") }
for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    let output = URL(fileURLWithPath: folder).appendingPathComponent("\(pixels).png")
    let destination = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, draw(pixels: pixels), nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Couldn't write \(output.path)") }
}
