import AppKit

// Render the same artwork at every macOS icon size, including Retina sizes.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func render(points: Int, scale: Int) throws {
    let pixels = points * scale
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let factor = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: factor, y: factor)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 195, yRadius: 195)
    NSGradient(starting: .white, ending: NSColor(srgbRed: 0.88, green: 0.9, blue: 1, alpha: 1))!
        .draw(in: tile, angle: -65)

    func blossom(at center: CGPoint, color: NSColor) {
        let drawing = context.cgContext
        drawing.saveGState()
        drawing.translateBy(x: center.x, y: center.y)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: -206, y: -206, width: 412, height: 412)).fill()
        let petal = NSBezierPath()
        petal.move(to: CGPoint(x: -70, y: -40))
        petal.line(to: CGPoint(x: -70, y: 158))
        petal.curve(to: CGPoint(x: 84, y: 196),
                    controlPoint1: CGPoint(x: -70, y: 242), controlPoint2: CGPoint(x: 43, y: 269))
        petal.line(to: CGPoint(x: 108, y: 154))
        petal.lineCapStyle = .round
        for pass in 0..<2 {
            petal.lineWidth = pass == 0 ? 78 : 43
            (pass == 0 ? NSColor.white : color).setStroke()
            for _ in 0..<6 {
                petal.stroke()
                drawing.rotate(by: .pi / 3)
            }
        }
        drawing.restoreGState()
    }
    blossom(at: CGPoint(x: 390, y: 620), color: NSColor(srgbRed: 0.16, green: 0.64, blue: 0.96, alpha: 1))
    blossom(at: CGPoint(x: 634, y: 404), color: NSColor(srgbRed: 0.24, green: 0.18, blue: 0.72, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()

    let suffix = scale == 2 ? "@2x" : ""
    let filename = "icon_\(points)x\(points)\(suffix).png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appending(path: filename))
}

for points in [16, 32, 128, 256, 512] {
    try render(points: points, scale: 1)
    try render(points: points, scale: 2)
}
