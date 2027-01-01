import Foundation

struct Profile: Identifiable, Equatable {
    let core: URL
    let desktop: URL
    let isDefault: Bool

    var id: URL { core }
    var identity: AccountIdentity { AccountIdentity.read(from: core.appending(path: "auth.json")) }

    var desktopPID: pid_t? {
        let lock = desktop.appending(path: "SingletonLock")
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: lock.path),
              let suffix = target.split(separator: "-").last,
              let pid = pid_t(suffix), pid > 0 else { return nil }
        return pid
    }
}

struct Launch: Equatable {
    let application: URL
    let arguments: [String]
    let environment: [String: String]
}

struct ProfileStore {
    let home: URL
    let application: URL
    private let files = FileManager.default

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        application: URL = URL(filePath: "/Applications/ChatGPT.app")
    ) {
        self.home = home
        self.application = application
    }

    private var sharedHome: URL { home.appending(path: ".codex", directoryHint: .isDirectory) }
    private var support: URL {
        home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
    }
    private var launcherHome: URL { support.appending(path: "ChatGPT Profiles", directoryHint: .isDirectory) }
    private var profilesHome: URL { launcherHome.appending(path: "Profiles", directoryHint: .isDirectory) }
    private var hasSharedDatabase: Bool {
        files.fileExists(atPath: sharedHome.appending(path: "state_5.sqlite").path)
    }
    private var backend: URL {
        application.appending(path: "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
    }

    var defaultProfile: Profile {
        Profile(core: sharedHome, desktop: support.appending(path: "Codex", directoryHint: .isDirectory), isDefault: true)
    }

    func profiles() throws -> [Profile] {
        guard files.fileExists(atPath: profilesHome.path) else { return [defaultProfile] }
        let directories = try files.contentsOfDirectory(
            at: profilesHome,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
            options: .skipsHiddenFiles
        )
        let managed = try directories.compactMap { directory -> (Profile, Date)? in
            guard UUID(uuidString: directory.lastPathComponent) != nil else { return nil }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey])
            guard values.isDirectory == true else { return nil }
            let stablePath = profilesHome.appending(path: directory.lastPathComponent, directoryHint: .isDirectory)
            return (profile(in: stablePath), values.creationDate ?? .distantPast)
        }
        return [defaultProfile] + managed.sorted { $0.1 < $1.1 }.map(\.0)
    }

    func profileForSignIn() throws -> Profile {
        guard hasSharedDatabase else { return defaultProfile }
        if let pending = try profiles().first(where: { !$0.isDefault && $0.identity == .signedOut }) {
            return pending
        }
        return profile(in: profilesHome.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    }

    func prepareLaunch(for profile: Profile) throws -> Launch {
        guard files.isExecutableFile(atPath: backend.path) else {
            throw LauncherError.appMissing
        }
        var environment = [
            "CODEX_HOME": profile.core.path,
            "CODEX_ELECTRON_USER_DATA_PATH": profile.desktop.path,
        ]
        if !profile.isDefault {
            try prepareSharedProfile(profile)
            environment["CODEX_SQLITE_HOME"] = sharedHome.path
            environment["CODEX_ELECTRON_PRIMARY_RUNTIME_UPDATE_MODE"] = "manual"
        }
        // Only wrap the local CLI. Forcing the cloud transport onto the CLI
        // duplicates the remote-control server.
        environment["CODEX_CLI_PATH"] = try prepareBackend(for: profile).path
        return Launch(
            application: application,
            arguments: ["--user-data-dir=\(profile.desktop.path)"],
            environment: environment
        )
    }

    private func profile(in directory: URL) -> Profile {
        Profile(
            core: directory.appending(path: "core", directoryHint: .isDirectory),
            desktop: directory.appending(path: "desktop", directoryHint: .isDirectory),
            isDefault: false
        )
    }

    private func prepareSharedProfile(_ profile: Profile) throws {
        guard hasSharedDatabase else {
            throw LauncherError.defaultSetupRequired
        }
        try createPrivateDirectory(profile.core)
        try createPrivateDirectory(profile.desktop)
        for name in [
            "sessions", "archived_sessions", "attachments", "thread-writer-locks",
            "session_index.jsonl", "session_index.jsonl.lock",
        ] {
            try share(name, with: profile.core)
        }
        let config = profile.core.appending(path: "config.toml")
        if !files.fileExists(atPath: config.path) {
            try Data("""
            cli_auth_credentials_store = "file"
            log_dir = "log"
            thread_unload_delay_secs = 1

            """.utf8).write(to: config, options: .withoutOverwriting)
        }
    }

    private func share(_ name: String, with core: URL) throws {
        let target = sharedHome.appending(path: name)
        let link = core.appending(path: name)
        if let destination = try? files.destinationOfSymbolicLink(atPath: link.path) {
            guard destination == target.path else {
                throw LauncherError.storageConflict(name)
            }
            return
        }
        guard !files.fileExists(atPath: link.path) else {
            throw LauncherError.storageConflict(name)
        }
        try files.createSymbolicLink(at: link, withDestinationURL: target)
    }

    private func prepareBackend(for profile: Profile) throws -> URL {
        try createPrivateDirectory(launcherHome)
        let helper = Bundle.main.bundleURL.appending(path: "Contents/MacOS/ProfileBridge")
        func quote(_ url: URL) -> String {
            "'" + url.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        // Desktop may reload credentials from a login shell before spawning Codex.
        // Only managed profiles clear them. Keep other CLI invocations untouched.
        let credentials = profile.isDefault ? "" : "unset OPENAI_API_KEY CODEX_API_KEY CODEX_ACCESS_TOKEN"
        let contents = Data("""
        #!/bin/sh
        \(credentials)
        if [ -x \(quote(helper)) ]; then
          previous=''
          for arg do
            if [ "$previous" = app-server ] && [ "$arg" = --analytics-default-enabled ]; then
              exec \(quote(helper)) \(quote(backend)) "$@"
            fi
            previous=$arg
          done
        fi
        exec \(quote(backend)) "$@"

        """.utf8)
        let shim = launcherHome.appending(path: profile.isDefault ? "codex-default" : "codex")
        if (try? Data(contentsOf: shim)) != contents {
            try contents.write(to: shim, options: .atomic)
        }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shim.path)
        return shim
    }

    private func createPrivateDirectory(_ directory: URL) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

enum LauncherError: LocalizedError {
    case appMissing
    case defaultSetupRequired
    case storageConflict(String)

    var errorDescription: String? {
        switch self {
        case .appMissing:
            "Install ChatGPT in Applications before opening an account."
        case .defaultSetupRequired:
            "Open your existing account in ChatGPT and finish setup before adding another account."
        case let .storageConflict(name):
            "The profile’s shared \(name) path has changed. Its existing data was kept."
        }
    }
}
