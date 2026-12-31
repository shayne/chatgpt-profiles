import AppKit
@preconcurrency import ApplicationServices
import SwiftUI

/// Click-through windows live above the Dock. The signed ChatGPT app owns its tiles.
@MainActor
final class DockBadges: NSObject {
    private let store = ProfileStore()
    private var badges: [pid_t: Badge] = [:]
    private var dockList: AXUIElement?
    private var tiles: [pid_t: AXUIElement] = [:]
    private var dockPID: pid_t?
    private var enabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "hideDockBadges") }
        set { UserDefaults.standard.set(!newValue, forKey: "hideDockBadges") }
    }

    private var displayLink: CADisplayLink?
    private weak var display: NSScreen?
    private var followUntil: CFTimeInterval = 0
    private var idleCheck: CFTimeInterval = 0
    private var switcherItems: [pid_t: AXUIElement] = [:]
    private var switcherList: AXUIElement?
    private var switcherCount = 0
    private let switcherSpace = SwitcherSpace()
    private var dockApplication: AXUIElement?

    func start() {
        Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.refreshAccounts()
                self.syncDisplay()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func enable() {
        enabled = true
        refreshAccounts()
        syncDisplay()
    }

    func configure() {
        let alert = NSAlert()
        alert.messageText = "Profile badges"
        alert.informativeText = "Show your profile on ChatGPT icons in the Dock and ⌘Tab, with your email on Dock hover."
        alert.addButton(withTitle: enabled ? "Hide Badges" : "Show Badges")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { enabled.toggle() }
        refreshAccounts()
        syncDisplay()
    }

    private func syncDisplay() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if badges.isEmpty || screen != display {
            displayLink?.invalidate()
            displayLink = nil
            display = nil
        }
        guard displayLink == nil, !badges.isEmpty, let screen else { return }
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let hz = Float(max(60, screen.maximumFramesPerSecond))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: hz, preferred: hz)
        link.add(to: .main, forMode: .common)
        displayLink = link
        display = screen
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !badges.isEmpty else { return }
        if NSEvent.modifierFlags.contains(.command) {
            updateSwitcher()
        } else if switcherList != nil {
            clearSwitcher()
        }
        guard let list = dockList else { return }
        let mouse = NSEvent.mouseLocation
        let now = link.timestamp
        if let frame = display?.frame, frame.contains(mouse) {
            if mouse.y < frame.minY + 180 || mouse.x < frame.minX + 180 || mouse.x > frame.maxX - 180 {
                followUntil = now + 1
            }
        } else {
            syncDisplay()
            followUntil = now + 1
        }
        guard now <= followUntil || now >= idleCheck else { return }
        idleCheck = now + 0.25
        if tiles.count != badges.count { matchTiles(in: list) }
        for (pid, badge) in badges {
            guard let tile = tiles[pid], let frame = Self.frame(of: tile) else {
                tiles[pid] = nil
                badge.hideDock()
                continue
            }
            // During auto-hide the tile's midpoint leaves the screen before its icon does.
            guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) else {
                badge.hideDock()
                continue
            }
            let projected = badge.motion.position(frame, at: now, target: link.targetTimestamp)
            badge.place(on: projected, screen: screen.frame,
                        hovered: switcherList == nil && frame.contains(mouse) && NSEvent.pressedMouseButtons == 0)
        }
    }

    private func updateSwitcher() {
        guard let dockApplication,
              let list = Self.children(of: dockApplication).first(where: {
                  Self.attribute($0, "AXSubrole") as? String == "AXProcessSwitcherList"
              }) else {
            if switcherList != nil { clearSwitcher() }
            return
        }
        let buttons = Self.children(of: list)
        if switcherList != list || switcherCount != buttons.count {
            clearSwitcher()
            let indices = buttons.indices.filter { Self.attribute(buttons[$0], "AXTitle") as? String == "ChatGPT" }
            let mapping = SwitcherOrder.match(order: SwitcherOrder.current(), count: buttons.count,
                                              indices: indices, accounts: Set(badges.keys))
            switcherList = list
            switcherCount = buttons.count
            switcherItems = mapping.mapValues { buttons[$0] }
        }
        for (pid, button) in switcherItems {
            guard let frame = Self.frame(of: button) else { clearSwitcher(); return }
            badges[pid]?.showSwitcher(on: frame)
        }
        switcherSpace?.present(switcherItems.keys.compactMap { badges[$0]?.switcher })
    }

    private func clearSwitcher() {
        switcherList = nil
        switcherItems.removeAll()
        badges.values.forEach { $0.hideSwitcher() }
        switcherSpace?.dismiss()
    }

    private func refreshAccounts() {
        guard enabled, DockAccess.granted, let accounts = try? store.accountRows(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else {
            clearSwitcher()
            hideAll()
            badges.removeAll()
            tiles.removeAll()
            return
        }
        if dock.processIdentifier != dockPID || dockList == nil {
            dockPID = dock.processIdentifier
            let application = AXUIElementCreateApplication(dock.processIdentifier)
            AXUIElementSetMessagingTimeout(application, 0.15)
            dockApplication = application
            dockList = Self.children(of: application).first { Self.attribute($0, "AXSubrole") as? String != "AXProcessSwitcherList" }
            clearSwitcher()
            tiles.removeAll()
        }
        var live: [pid_t: Badge] = [:]
        for account in accounts {
            guard let pid = account.profile.desktopPID,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleURL?.standardizedFileURL.path == store.application.path else { continue }
            if let current = badges[pid], current.account == account {
                live[pid] = current
            } else {
                badges[pid]?.hide()
                live[pid] = Badge(account: account, launched: app.launchDate ?? .distantPast)
            }
        }
        for (pid, badge) in badges where live[pid] == nil {
            badge.hide()
            tiles[pid] = nil
        }
        if live.keys != badges.keys { clearSwitcher() }
        badges = live
        if let dockList, !badges.isEmpty { matchTiles(in: dockList) }
    }

    // Dock exposes the bundle URL and an AX element for each tile, but the PID
    // belongs to Dock itself. Keep element identities across reordering.
    private func matchTiles(in list: AXUIElement) {
        let candidates = Self.children(of: list).filter { tile in
            guard let url = Self.attribute(tile, "AXURL") as? URL,
                  url.standardizedFileURL.path == store.application.path else { return false }
            return Self.attribute(tile, "AXIsApplicationRunning") as? Bool == true
        }
        guard candidates.count == badges.count else {
            tiles.removeAll()
            return
        }
        tiles = tiles.filter { _, old in candidates.contains { CFEqual(old, $0) } }
        let remaining = candidates.filter { tile in !tiles.values.contains { CFEqual(tile, $0) } }
        let processes = badges.filter { tiles[$0.key] == nil }.sorted { $0.value.launched < $1.value.launched }
        for (process, tile) in zip(processes, remaining) { tiles[process.key] = tile }
    }

    private func hideAll() { badges.values.forEach { $0.hide() } }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func frame(of tile: AXUIElement) -> CGRect? {
        guard let value = attribute(tile, "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID(),
              let main = NSScreen.screens.first else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &frame), frame.width > 0 else { return nil }
        frame.origin.y = main.frame.maxY - frame.maxY
        return frame
    }
}

@MainActor
private final class Badge {
    var motion = DockMotion()
    let account: AccountRowModel
    let launched: Date
    private let image = OverlayPanel()
    let switcher = OverlayPanel()
    private var switcherSize: CGFloat = 0
    private let tooltip = OverlayPanel()
    private let caption: DockCaption
    private var size: CGFloat = 0

    init(account: AccountRowModel, launched: Date) {
        self.account = account
        self.launched = launched
        caption = DockCaption(email: account.label)
        switcher.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
        tooltip.contentView = caption
    }

    func place(on tile: CGRect, screen: CGRect, hovered: Bool) {
        let span = min(tile.width, tile.height)
        let diameter = min(48, max(16, (span * 0.405).rounded()))
        if size != diameter {
            size = diameter
            image.contentView = avatar(diameter)
        }
        let offset = span * 0.27
        let center = CGPoint(x: tile.midX + offset, y: tile.midY - offset + 2)
        image.show(at: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
        guard hovered else {
            tooltip.orderOutIfVisible()
            return
        }
        let layout = DockCaptionLayout(tile: tile, screen: screen, textWidth: caption.textWidth)
        caption.placement = layout
        tooltip.show(at: layout.frame)
    }

    private func avatar(_ diameter: CGFloat) -> NSView {
        NSHostingView(rootView: Avatar(account: account, size: diameter - 3)
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .padding(1.5))
    }

    func showSwitcher(on tile: CGRect) {
        let span = min(tile.width, tile.height)
        let diameter = min(48, max(16, (span * 0.34).rounded()))
        if switcherSize != diameter {
            switcherSize = diameter
            switcher.contentView = avatar(diameter)
        }
        switcher.show(at: CGRect(x: tile.midX + span * 0.28 - diameter / 2,
                                 y: tile.midY - span * 0.28 - diameter / 2,
                                 width: diameter, height: diameter))
    }

    func hideSwitcher() { switcher.orderOutIfVisible() }

    func hide() {
        hideDock()
        hideSwitcher()
    }

    func hideDock() {
        motion = DockMotion()
        image.orderOutIfVisible()
        tooltip.orderOutIfVisible()
    }
}

/// AX reports the current Dock position. The panel is composited on the next
/// refresh. Lead by at most one sample along the Dock's hide/reveal axis.
struct DockMotion {
    private var previous: (frame: CGRect, time: CFTimeInterval)?

    mutating func position(_ tile: CGRect, at time: CFTimeInterval, target: CFTimeInterval) -> CGRect {
        defer { previous = (tile, time) }
        guard let previous else { return tile }
        let elapsed = time - previous.time
        guard elapsed > 0, elapsed < 0.04, target > time,
              abs(tile.width - previous.frame.width) < 0.1,
              abs(tile.height - previous.frame.height) < 0.1 else { return tile }
        let side = tile.width > tile.height
        let delta = side ? tile.midX - previous.frame.midX : tile.midY - previous.frame.midY
        let lateral = side ? tile.midY - previous.frame.midY : tile.midX - previous.frame.midX
        guard abs(lateral) < 0.1, abs(delta) > 0.25, abs(delta) < elapsed * 1_500 else { return tile }
        let lead = max(-10, min(10, delta * min(1, (target - time) / elapsed)))
        return tile.offsetBy(dx: side ? lead : 0, dy: side ? 0 : lead)
    }
}

@MainActor
private final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func show(at rect: CGRect) {
        let target = dockOverlayFrame(rect)
        if frame != target { setFrame(target, display: true) }
        if !isVisible { orderFrontRegardless() }
    }

    func orderOutIfVisible() {
        if isVisible { orderOut(nil) }
    }
}

// Dock tiles can sit between points. Rounding both edges outward adds a
// point to the panel on each refresh if its previous size is reused.
func dockOverlayFrame(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width, height: rect.height)
}
