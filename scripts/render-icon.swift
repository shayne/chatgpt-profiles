import AppKit

// Render the same artwork at every macOS icon size, including Retina sizes.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let artwork = NSImage(contentsOfFile: "App/DoubleBlossom.png")!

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

    // Fit the white tile to the macOS 824 pt grid, trimming transparent bleed.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    NSBezierPath(roundedRect: tile, xRadius: 195, yRadius: 195).addClip()
    context.imageInterpolation = .high
    artwork.draw(in: tile, from: NSRect(x: 60, y: 55, width: 1112, height: 1112),
                 operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    let suffix = scale == 2 ? "@2x" : ""
    let filename = "icon_\(points)x\(points)\(suffix).png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appending(path: filename))
}

for points in [16, 32, 128, 256, 512] {
    try render(points: points, scale: 1)
    try render(points: points, scale: 2)
}
