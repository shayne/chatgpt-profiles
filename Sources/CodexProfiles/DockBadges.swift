import AppKit
@preconcurrency import ApplicationServices
import SwiftUI

/// Click-through windows live above the Dock. The signed ChatGPT app owns its tiles.
@MainActor
final class DockBadges {
    private let store = ProfileStore()
    private var badges: [pid_t: Badge] = [:]
    private var dockList: AXUIElement?
    private var tiles: [pid_t: AXUIElement] = [:]
    private var refreshAfter = Date.distantPast
    private var dockPID: pid_t?
    private var enabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "hideDockBadges") }
        set { UserDefaults.standard.set(!newValue, forKey: "hideDockBadges") }
    }

    func start() {
        Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = self?.update() else { break }
                try? await Task.sleep(for: .milliseconds(delay))
            }
        }
    }

    func configure() {
        if !AXIsProcessTrusted() {
            enabled = true
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Dock profile badges"
        alert.informativeText = "Show a profile photo or initial on each ChatGPT icon and the account email on hover."
        alert.addButton(withTitle: enabled ? "Hide Badges" : "Show Badges")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { enabled.toggle() }
        refreshAfter = .distantPast
    }

    private func update() -> Int {
        if Date() >= refreshAfter {
            refreshAfter = Date().addingTimeInterval(2)
            refreshAccounts()
        }
        guard !badges.isEmpty, let list = dockList else { return 1000 }
        let mouse = NSEvent.mouseLocation
        let nearEdge = NSScreen.screens.contains { screen in
            let frame = screen.frame
            return frame.contains(mouse) && (mouse.y < frame.minY + 155 ||
                mouse.x < frame.minX + 155 || mouse.x > frame.maxX - 155)
        }
        if tiles.count != badges.count || NSEvent.pressedMouseButtons != 0 {
            matchTiles(in: list)
        }
        let frames = tiles.compactMapValues { Self.frame(of: $0) }
        guard frames.count == badges.count else {
            tiles.removeAll()
            hideAll()
            return 150
        }
        for (pid, badge) in badges {
            guard let frame = frames[pid],
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) })
            else {
                badge.hide()
                continue
            }
            badge.place(on: frame, screen: screen.frame, hovered: frame.contains(mouse))
        }
        return nearEdge ? 33 : 250
    }

    private func refreshAccounts() {
        guard enabled, AXIsProcessTrusted(), let accounts = try? store.accountRows(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else {
            hideAll()
            badges.removeAll()
            tiles.removeAll()
            return
        }
        if dock.processIdentifier != dockPID || dockList == nil {
            dockPID = dock.processIdentifier
            let application = AXUIElementCreateApplication(dock.processIdentifier)
            AXUIElementSetMessagingTimeout(application, 0.15)
            dockList = Self.children(of: application).first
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
    let account: AccountRowModel
    let launched: Date
    private let image = OverlayPanel()
    private let tooltip = OverlayPanel()
    private let tooltipSize: CGSize
    private var size: CGFloat = 0

    init(account: AccountRowModel, launched: Date) {
        self.account = account
        self.launched = launched
        let label = NSTextField(labelWithString: account.label)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        label.frame.origin = CGPoint(x: 10, y: 6)
        tooltipSize = CGSize(width: ceil(label.frame.width) + 20, height: ceil(label.frame.height) + 12)
        tooltip.setContentSize(tooltipSize)
        tooltip.contentView?.wantsLayer = true
        tooltip.contentView?.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.88).cgColor
        tooltip.contentView?.layer?.cornerRadius = 9
        tooltip.contentView?.addSubview(label)
    }

    func place(on tile: CGRect, screen: CGRect, hovered: Bool) {
        let span = min(tile.width, tile.height)
        let diameter = min(48, max(16, (span * 0.405).rounded()))
        if size != diameter {
            size = diameter
            let avatar = Avatar(account: account, size: diameter - 3)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .padding(1.5)
            image.contentView = NSHostingView(rootView: avatar)
        }
        let offset = span * 0.27
        let center = CGPoint(x: tile.midX + offset, y: tile.midY - offset + 2)
        image.show(at: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
        guard hovered else {
            tooltip.orderOutIfVisible()
            return
        }
        var frame = CGRect(origin: .zero, size: tooltipSize)
        frame.origin.x = min(max(screen.minX + 6, tile.midX - frame.width / 2), screen.maxX - frame.width - 6)
        frame.origin.y = min(screen.maxY - frame.height - 8, tile.maxY + 36)
        tooltip.show(at: frame)
    }

    func hide() {
        image.orderOutIfVisible()
        tooltip.orderOutIfVisible()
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
