import AppKit
import Sparkle
import SwiftUI

@main
struct ChatGPTProfilesApp: App {
    @NSApplicationDelegateAdaptor(DockMenu.self) private var dockMenu
    @Environment(\.openWindow) private var openWindow
    @State private var setup = !DockAccess.granted && !UserDefaults.standard.bool(forKey: "skippedDockSetup")
    private let updates: SPUStandardUpdaterController?

    init() {
        if Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil {
            updates = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
            )
        } else {
            updates = nil
        }
    }

    var body: some Scene {
        Window("ChatGPT Profiles", id: "accounts") {
            VStack(spacing: 0) {
                if setup {
                    DockSetup { granted in
                        UserDefaults.standard.set(!granted, forKey: "skippedDockSetup")
                        if granted { dockMenu.enableBadges() }
                        setup = false
                    }
                } else {
                    AccountPicker()
                }
            }
            .onAppear {
                dockMenu.showPicker = { [openWindow] in openWindow(id: "accounts") }
            }
            .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Profile Badges…") {
                    if DockAccess.granted { dockMenu.configureBadges() }
                    else { setup = true }
                }
                if let updates {
                    Button("Check for Updates…") { updates.checkForUpdates(nil) }
                }
            }
        }
    }
}

private struct AccountPicker: View {
    private let store = ProfileStore()
    @State private var accounts: [AccountRowModel] = []
    @State private var opening = false
    @State private var errorMessage = ""
    @State private var showsError = false
    @State private var showingThreads = false

    var body: some View {
        VStack(spacing: 15) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 58, height: 58)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                if !accounts.isEmpty {
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(accounts) { account in
                                accountRow(account)
                            }
                        }
                        .padding(4)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(220, CGFloat(accounts.count) * 51 + 8))
                    Divider().padding(.horizontal, 14)
                }
                HStack(spacing: 4) {
                    addAccountRow
                    if accounts.count > 1 {
                        Button { showingThreads = true } label: {
                            Image(systemName: "lock.open")
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.borderless)
                        .focusEffectDisabled()
                        .help("Release a thread for another account")
                        .accessibilityLabel("Release thread")
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                        .padding(.trailing, 8)
                    }
                }.padding(4)
            }
        }
        .padding(.horizontal, 17)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: 386)
        .containerBackground(.ultraThinMaterial, for: .window)
        .disabled(opening)
        .sheet(isPresented: $showingThreads) {
            ThreadPicker(accounts: accounts)
        }
        .onAppear { refreshAccounts() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccounts()
        }
        .alert("Couldn’t open ChatGPT", isPresented: $showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    private func accountRow(_ account: AccountRowModel) -> some View {
        Button {
            Task { await openAccount(account.profile) }
        } label: {
            PickerRow(title: account.label, opensAccount: true) {
                Avatar(account: account)
            }
        }
        .buttonStyle(PickerButtonStyle())
        .focusEffectDisabled()
        .help("Open ChatGPT as \(account.label)")
    }

    private var addAccountRow: some View {
        Button {
            Task { await addAccount() }
        } label: {
            PickerRow(title: "Add account", opensAccount: false) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.10), in: .circle)
            }
        }
        .buttonStyle(PickerButtonStyle())
        .focusEffectDisabled()
        .keyboardShortcut("n", modifiers: [.command, .shift])
    }

    private func refreshAccounts() {
        do {
            accounts = try store.accountRows()
        } catch {
            show(error)
        }
    }

    private func addAccount() async {
        do {
            await openAccount(try store.profileForSignIn())
        } catch {
            show(error)
        }
    }

    private func openAccount(_ profile: Profile) async {
        guard !opening else { return }
        opening = true
        defer {
            opening = false
            refreshAccounts()
        }
        do {
            try await store.open(profile)
        } catch {
            show(error)
        }
    }

    private func show(_ error: any Error) {
        errorMessage = error.localizedDescription
        showsError = true
    }
}

struct AccountRowModel: Identifiable, Equatable {
    let profile: Profile
    let identity: AccountIdentity
    let index: Int
    var color: Color {
        let palette: [Color] = [.indigo, .teal, .pink, .blue, .purple, .orange]
        return palette[index % palette.count]
    }

    var id: Profile.ID { profile.id }
    var label: String { identity.label }
}

@MainActor
extension ProfileStore {
    func accountRows() throws -> [AccountRowModel] {
        try profiles().enumerated().compactMap { index, profile in
            let identity = profile.identity
            guard identity != .signedOut else { return nil }
            return AccountRowModel(profile: profile, identity: identity, index: index)
        }
    }

    func open(_ profile: Profile) async throws {
        let launch = try prepareLaunch(for: profile)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = launch.arguments
        configuration.environment = launch.environment
        _ = try await NSWorkspace.shared.openApplication(at: launch.application, configuration: configuration)
    }
}

@MainActor
private final class DockMenu: NSObject, NSApplicationDelegate {
    private let store = ProfileStore()
    private let badges = DockBadges()
    var showPicker: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        badges.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Badge panels can be visible even when the account picker is closed.
        guard let showPicker else { return true }
        sender.setActivationPolicy(.regular)
        showPicker()
        sender.activate()
        return false
    }

    func configureBadges() {
        badges.configure()
    }

    func enableBadges() {
        badges.enable()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let accounts = try? store.accountRows(), !accounts.isEmpty else { return nil }
        let menu = NSMenu()
        for account in accounts {
            let item = menu.addItem(withTitle: account.label, action: #selector(openAccount), keyEquivalent: "")
            item.target = self
            let renderer = ImageRenderer(content: Avatar(account: account, size: 20))
            renderer.scale = 2
            item.image = renderer.nsImage
            item.representedObject = account.profile
        }
        return menu
    }

    @objc private func openAccount(_ sender: NSMenuItem) {
        guard let profile = sender.representedObject as? Profile else { return }
        Task {
            do {
                try await store.open(profile)
            } catch {
                NSApp.presentError(error)
            }
        }
    }
}

private struct PickerRow<Leading: View>: View {
    let title: String
    let opensAccount: Bool
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 11) {
            leading.accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 5)
            if opensAccount {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .contentShape(.rect)
    }
}

private struct PickerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverableRow(configuration: configuration)
    }

    private struct HoverableRow: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused
        @State private var hovering = false

        private var fillOpacity: Double {
            if configuration.isPressed { return 0.12 }
            return hovering || focused ? 0.07 : 0
        }

        var body: some View {
            configuration.label
                .background(.primary.opacity(fillOpacity), in: .rect(cornerRadius: 10))
                .onHover { hovering = $0 }
        }
    }
}

struct Avatar: View {
    let account: AccountRowModel
    var size: CGFloat = 32

    var body: some View {
        AsyncImage(url: account.identity.picture) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }

    private var fallback: some View {
        ZStack {
            Circle().fill(account.color.gradient)
            if let initial = account.identity.initial {
                Text(initial).font(.system(size: size * 0.53, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
    }
}
