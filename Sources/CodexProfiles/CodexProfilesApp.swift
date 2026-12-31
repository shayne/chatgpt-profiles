import AppKit
import Sparkle
import SwiftUI

@main
struct CodexProfilesApp: App {
    @NSApplicationDelegateAdaptor(DockMenu.self) private var dockMenu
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
        Window("Codex Profiles", id: "accounts") {
            AccountPicker()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            CommandGroup(after: .appInfo) {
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

    var body: some View {
        VStack(spacing: 15) {
            Image(nsImage: chatGPTIcon)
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
                addAccountRow.padding(4)
            }
        }
        .padding(.horizontal, 17)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: 386)
        .containerBackground(.ultraThinMaterial, for: .window)
        .disabled(opening)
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

    private var chatGPTIcon: NSImage {
        if FileManager.default.fileExists(atPath: store.application.path) {
            return NSWorkspace.shared.icon(forFile: store.application.path)
        }
        return NSImage(systemSymbolName: "person.2.crop.square.stack", accessibilityDescription: nil) ?? NSImage()
    }

    private func accountRow(_ account: AccountRowModel) -> some View {
        Button {
            Task { await openAccount(account.profile) }
        } label: {
            PickerRow(title: account.label, icon: account.dockIcon) {
                Avatar(identity: account.identity)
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
            PickerRow(title: "Add account", icon: nil) {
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

private struct AccountRowModel: Identifiable {
    let profile: Profile
    let identity: AccountIdentity
    let dockIcon: NSImage

    var id: Profile.ID { profile.id }
    var label: String { identity.label }
}

@MainActor
private extension ProfileStore {
    func accountRows() throws -> [AccountRowModel] {
        try profiles().compactMap { profile in
            let identity = profile.identity
            guard identity != .signedOut else { return nil }
            let style = DockStyle.read(in: profile.core)
            let resource = application.appending(path: "Contents/Resources/\(style.imageName)")
            let icon = NSImage(contentsOf: resource) ?? NSWorkspace.shared.icon(forFile: application.path)
            icon.size = NSSize(width: 20, height: 20)
            return AccountRowModel(profile: profile, identity: identity, dockIcon: icon)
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

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let accounts = try? store.accountRows(), !accounts.isEmpty else { return nil }
        let menu = NSMenu()
        for account in accounts {
            let item = menu.addItem(withTitle: account.label, action: #selector(openAccount), keyEquivalent: "")
            item.target = self
            item.image = account.dockIcon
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
    let icon: NSImage?
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 11) {
            leading.accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 5)
            if let icon {
                Image(nsImage: icon).accessibilityHidden(true)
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

private struct Avatar: View {
    let identity: AccountIdentity

    var body: some View {
        AsyncImage(url: identity.picture) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                fallback
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(.circle)
    }

    private var fallback: some View {
        ZStack {
            Circle().fill(.secondary.opacity(0.14))
            if let initial = identity.initial {
                Text(initial).font(.system(size: 13, weight: .semibold))
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
