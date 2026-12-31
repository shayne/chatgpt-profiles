import AppKit
@preconcurrency import ApplicationServices
import SwiftUI

enum DockAccess {
    static let bundleID = "com.apple.dock"
    static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    static var pane: String {
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    // The scoped AX key first ships in 27.3. Resolve at runtime for older build SDKs.
    static let targetKey: String? = {
        guard #available(macOS 27.3, *),
              let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "kAXTrustedCheckOptionTargetBundleIdentifier")
        else { return nil }
        return address.load(as: Unmanaged<CFString>?.self)?.takeUnretainedValue() as String?
    }()

    static var granted: Bool {
        guard let targetKey else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions([targetKey: bundleID] as CFDictionary)
    }

    static func requestDock() {
        guard let targetKey else { return }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([targetKey: bundleID, prompt: true] as CFDictionary)
    }
}

struct DockSetup: View {
    let finish: (Bool) -> Void
    @State private var guiding = false
    @State private var openFailed = false
    @State private var window: NSWindow?
    @State private var originalCenter: CGPoint?
    private let scoped = DockAccess.targetKey != nil

    var body: some View {
        VStack(spacing: 12) {
            DragIcon()
                .frame(width: 58, height: 58)
                .help("Drag ChatGPT Profiles into System Settings")
            if guiding {
                Text(DockAccess.pane).font(.headline)
                VStack(alignment: .leading, spacing: 9) {
                    if openFailed {
                        Text("Open System Settings → Privacy & Security → \(DockAccess.pane).")
                    }
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text("Tell accounts apart").font(.title2.weight(.semibold))
                Text("Show a profile badge on each ChatGPT icon in the Dock and ⌘Tab. Allow access so ChatGPT Profiles can locate those icons.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(guiding ? "Back" : "Not Now") {
                    if guiding { restore(); guiding = false }
                    else { finish(false) }
                }
                Button(scoped && !guiding ? "Allow Dock Access" : "Open Settings") {
                    window = NSApp.keyWindow ?? NSApp.windows.first { $0.identifier?.rawValue == "accounts" }
                    if originalCenter == nil, let window {
                        originalCenter = CGPoint(x: window.frame.midX, y: window.frame.midY)
                    }
                    if scoped && !guiding { DockAccess.requestDock() }
                    else { openFailed = !NSWorkspace.shared.open(DockAccess.settings) }
                    guiding = true
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .focusEffectDisabled()
            .padding(.top, 4)
        }
        .padding(.horizontal, 22)
        .padding(.top, 13)
        .padding(.bottom, 21)
        .frame(width: guiding ? 306 : 386)
        .fixedSize(horizontal: false, vertical: true)
        .containerBackground(.ultraThinMaterial, for: .window)
        .onDisappear { restore() }
        .task {
            while !Task.isCancelled {
                if DockAccess.granted {
                    let returning = guiding && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
                    restore()
                    finish(true)
                    if returning { NSApp.activate() }
                    return
                }
                if guiding { followSettings() }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    private var steps: [String] {
        if scoped {
            return [
                "Allow access to Dock if macOS asks.",
                "In Settings, select ChatGPT Profiles. If missing, click + and choose it under Recently Requested or drag the icon above into the file picker.",
                "Include Dock in the allowed apps, then confirm the change."
            ]
        }
        return [
            "Turn on ChatGPT Profiles in the app list.",
            "If it’s missing, drag the icon above into the list or click + to add it.",
            "Confirm the change if macOS asks."
        ]
    }

    private func restore() {
        guard let window else { return }
        window.level = .normal
        if let originalCenter {
            window.setFrameOrigin(CGPoint(x: originalCenter.x - window.frame.width / 2,
                                          y: originalCenter.y - window.frame.height / 2))
        }
        originalCenter = nil
    }

    // Use only public window bounds before consent. Never read Settings controls.
    private func followSettings() {
        guard let window, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.apple.systempreferences",
              let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            window?.level = .normal
            return
        }
        for item in windows.reversed() {
            guard item[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  item[kCGWindowLayer as String] as? Int == 0,
                  let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  var frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 600, frame.height >= 320 else { continue }
            frame.origin.y = top - frame.maxY
            guard let visible = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) })?.visibleFrame else { return }
            let size = window.frame.size
            let right = frame.maxX + 12
            let left = frame.minX - size.width - 12
            let x = right + size.width < visible.maxX ? right : max(visible.minX, left)
            let y = min(visible.maxY - size.height, max(visible.minY, frame.midY - size.height / 2))
            let origin = CGPoint(x: x.rounded(), y: y.rounded())
            window.level = .floating
            if window.frame.origin != origin { window.setFrameOrigin(origin) }
            return
        }
    }
}

private struct DragIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> IconView {
        let view = IconView()
        view.image = NSApp.applicationIconImage
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("Drag ChatGPT Profiles into System Settings")
        return view
    }

    func updateNSView(_ nsView: IconView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IconView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class IconView: NSImageView, NSDraggingSource {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .link, .generic]
        }
    }
}
