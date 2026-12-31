import AppKit

/// AXTitle is read-only. Cover the Dock's caption in place, including its pointer.
/// On a bottom Dock the native capsule is about 86 × 26 pt, 9 pt above the tile.
struct DockCaptionLayout: Equatable {
    enum Edge { case bottom, left, right }
    let edge: Edge
    let frame: CGRect
    let pointer: CGFloat
    static let tip: CGFloat = 7
    static let bodyHeight: CGFloat = 32

    init(tile: CGRect, screen: CGRect, textWidth: CGFloat) {
        let width = min(max(110, ceil(textWidth) + 26), screen.width - 16)
        let height = Self.bodyHeight
        let side = tile.width > tile.height && tile.minY - screen.minY > min(
            abs(tile.minX - screen.minX), abs(screen.maxX - tile.maxX)
        )
        if side {
            edge = tile.midX < screen.midX ? .left : .right
            let x = edge == .left ? tile.maxX : tile.minX - width - Self.tip
            let y = min(max(screen.minY + 4, tile.midY - height / 2), screen.maxY - height - 4)
            frame = dockOverlayFrame(CGRect(x: x, y: y, width: width + Self.tip, height: height))
            pointer = height / 2
        } else {
            edge = .bottom
            let x = min(max(screen.minX + 4, tile.midX - width / 2), screen.maxX - width - 4)
            frame = dockOverlayFrame(CGRect(x: x, y: tile.maxY, width: width, height: height + Self.tip))
            pointer = min(max(tile.midX - frame.minX, 29), width - 29)
        }
    }
}

@MainActor
final class DockCaption: NSView {
    private let label: NSTextField
    let textWidth: CGFloat
    var placement: DockCaptionLayout? {
        didSet {
            guard placement != oldValue else { return }
            needsDisplay = true
            needsLayout = true
            window?.invalidateShadow()
        }
    }

    init(email: String) {
        label = NSTextField(labelWithString: email)
        label.font = .systemFont(ofSize: 13)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        textWidth = label.intrinsicContentSize.width
        super.init(frame: .zero)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let layout = placement else { return }
        let tip = DockCaptionLayout.tip
        let height = ceil(label.intrinsicContentSize.height)
        let x = layout.edge == .left ? tip : 0
        let y = layout.edge == .bottom ? tip : 0
        let width = bounds.width - (layout.edge == .bottom ? 0 : tip)
        label.frame = CGRect(x: x + 10, y: y + (DockCaptionLayout.bodyHeight - height) / 2,
                             width: width - 20, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout = placement else { return }
        // Draw a single continuous outline with the pointer facing the tile.
        let bottom = layout.edge == .bottom
        let w = bottom ? bounds.width : bounds.height
        let h = bottom ? bounds.height : bounds.width
        let y = DockCaptionLayout.tip
        let x = layout.pointer
        let r: CGFloat = bottom ? 15 : 9
        let base: CGFloat = bottom ? 13 : 7
        let path = NSBezierPath()
        path.move(to: CGPoint(x: x - base, y: y))
        path.curve(to: CGPoint(x: x, y: 0.5),
                   controlPoint1: CGPoint(x: x - base / 2, y: y),
                   controlPoint2: CGPoint(x: x - 3, y: 0.5))
        path.curve(to: CGPoint(x: x + base, y: y),
                   controlPoint1: CGPoint(x: x + 3, y: 0.5),
                   controlPoint2: CGPoint(x: x + base / 2, y: y))
        let corners = [CGPoint(x: w - 0.5, y: y), CGPoint(x: w - 0.5, y: h - 0.5),
                       CGPoint(x: 0.5, y: h - 0.5), CGPoint(x: 0.5, y: y)]
        for (corner, next) in zip(corners, Array(corners.dropFirst()) + [corners[0]]) {
            path.appendArc(from: corner, to: next, radius: r)
        }
        path.close()
        if !bottom {
            var transform = AffineTransform()
            if layout.edge == .left {
                transform.translate(x: 0, y: w)
                transform.rotate(byDegrees: -90)
            } else {
                transform.translate(x: h, y: 0)
                transform.rotate(byDegrees: 90)
            }
            path.transform(using: transform)
        }
        // Opaque fill prevents the system title from showing through.
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let top = NSColor(white: dark ? 0.29 : 0.99, alpha: 1)
        let bottomColor = NSColor(white: dark ? 0.21 : 0.91, alpha: 1)
        NSGradient(starting: bottomColor, ending: top)?.draw(in: path, angle: 90)
        NSColor(white: dark ? 1 : 0, alpha: 0.17).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }
}
