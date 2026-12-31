import Foundation
import Testing
@testable import ChatGPTProfiles

@Test func switcherBadgesFollowRecencyAndSkipAmbiguousMappings() {
    let accounts: Set<pid_t> = [101, 202, 303]
    let order: [pid_t?] = [303, 909, 101, 202]
    let match = SwitcherOrder.match(order: order, count: 4, indices: [0, 2, 3], accounts: accounts)
    #expect(match == [303: 0, 101: 2, 202: 3])
    #expect(SwitcherOrder.match(order: order, count: 4, indices: [0, 1, 3], accounts: accounts).isEmpty)
    #expect(SwitcherOrder.match(order: order, count: 5, indices: [0, 2, 3], accounts: accounts).isEmpty)
    #expect(SwitcherOrder.match(order: [], count: 4, indices: [0, 2, 3], accounts: accounts).isEmpty)
}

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

@Test func emailCoversTheDockTitleAndFollowsTheTileNearScreenEdges() {
    let screen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    let tile = CGRect(x: -162.3, y: 5, width: 68, height: 84)
    let nativeTitle = CGRect(x: tile.midX - 43, y: tile.maxY + 9, width: 86, height: 26)
    for width: CGFloat in [45, 180, 460, 2100] {
        let caption = DockCaptionLayout(tile: tile, screen: screen, textWidth: width)
        #expect(caption.frame.contains(nativeTitle))
        #expect(screen.contains(caption.frame))
        #expect(abs(caption.frame.minX + caption.pointer - tile.midX) < 1)
    }
}
