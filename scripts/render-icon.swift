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
    NSGradient(starting: NSColor(srgbRed: 0.31, green: 0.49, blue: 1, alpha: 1),
               ending: NSColor(srgbRed: 0.25, green: 0.09, blue: 0.69, alpha: 1))!
        .draw(in: tile, angle: -65)
    let back = NSBezierPath(roundedRect: NSRect(x: 253, y: 359, width: 438, height: 380),
                            xRadius: 88, yRadius: 88)
    NSColor(srgbRed: 0.47, green: 0.92, blue: 1, alpha: 1).setFill()
    back.fill()
    let front = NSBezierPath(roundedRect: NSRect(x: 352, y: 265, width: 438, height: 380),
                             xRadius: 88, yRadius: 88)
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.white.setFill()
    front.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor(srgbRed: 0.26, green: 0.22, blue: 0.81, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 503, y: 450, width: 136, height: 136)).fill()
    let shoulders = NSBezierPath()
    shoulders.move(to: NSPoint(x: 448, y: 349))
    shoulders.curve(to: NSPoint(x: 694, y: 349),
                    controlPoint1: NSPoint(x: 448, y: 456), controlPoint2: NSPoint(x: 694, y: 456))
    shoulders.curve(to: NSPoint(x: 448, y: 349),
                    controlPoint1: NSPoint(x: 694, y: 316), controlPoint2: NSPoint(x: 448, y: 316))
    shoulders.fill()
    NSGraphicsContext.restoreGraphicsState()

    let suffix = scale == 2 ? "@2x" : ""
    let filename = "icon_\(points)x\(points)\(suffix).png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appending(path: filename))
}

for points in [16, 32, 128, 256, 512] {
    try render(points: points, scale: 1)
    try render(points: points, scale: 2)
}
