import Foundation
import Testing
@testable import CodexProfiles

@Test func hoveringOverFractionalDockPositionsKeepsThePanelSizeStable() {
    let size = CGSize(width: 199, height: 28)
    var frame = CGRect(origin: .zero, size: size)
    for _ in 0..<300 {
        frame.origin = CGPoint(x: 1012.7 - frame.width / 2, y: 125.35)
        frame = dockOverlayFrame(frame)
    }
    #expect(frame.size == size)
    #expect(abs(frame.midX - 1012.7) <= 0.5)
}
