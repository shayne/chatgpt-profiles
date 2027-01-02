import Foundation
import Testing
@testable import ChatGPTProfiles

@Test func sharedLaunchSeparatesSignInAndReadsTheCanonicalThreadStore() throws {
    let fixture = try ProfileFixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    let first = try store.profileForSignIn()
    let launch = try store.prepareLaunch(for: first)
    let shared = fixture.root.appending(path: ".codex")
    #expect(launch.environment["CODEX_HOME"] == first.core.path)
    #expect(launch.environment["CODEX_ELECTRON_USER_DATA_PATH"] == first.desktop.path)
    #expect(launch.environment["CODEX_SQLITE_HOME"] == shared.path)
    #expect(try fixture.files.destinationOfSymbolicLink(atPath: first.core.appending(path: "sessions").path)
        == shared.appending(path: "sessions").path)
    #expect(try fixture.files.destinationOfSymbolicLink(atPath: first.core.appending(path: "thread-writer-locks").path)
        == shared.appending(path: "thread-writer-locks").path)
    #expect(!fixture.files.fileExists(atPath: first.core.appending(path: "auth.json").path))

    #expect(try store.profileForSignIn() == first)
    try Data(#"{"auth_mode":"apikey"}"#.utf8).write(to: first.core.appending(path: "auth.json"))
    var managed = [first]
    for _ in 0..<3 {
        let next = try store.profileForSignIn()
        _ = try store.prepareLaunch(for: next)
        try Data(#"{"auth_mode":"apikey"}"#.utf8).write(to: next.core.appending(path: "auth.json"))
        managed.append(next)
    }
    let reopened = try store.profiles()
    #expect(reopened.count == managed.count + 1)
    #expect(Set(reopened.map(\.id)) == Set(([store.defaultProfile] + managed).map(\.id)))
    let launches = try reopened.map { try store.prepareLaunch(for: $0) }
    for key in ["CODEX_HOME", "CODEX_ELECTRON_USER_DATA_PATH"] {
        #expect(Set(launches.compactMap { $0.environment[key] }).count == reopened.count)
    }
    for item in launches {
        // Forcing the durable host onto stdio starts a second local server
        // competing for the same account's remote enrollment.
        #expect(item.environment["CODEX_APP_SERVER_FORCE_CLI"] == nil)
        #expect((item.environment["CODEX_SQLITE_HOME"] ?? item.environment["CODEX_HOME"]) == shared.path)
    }
}

@Test func newProfileInstallsOnlyEnabledLocalPluginsOnce() throws {
    let fixture = try ProfileFixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    try fixture.replaceBackend(with: #"""
    #!/bin/sh
    set -eu
    test "$CODEX_SQLITE_HOME" = "$CODEX_HOME"
    test -z "${OPENAI_API_KEY-}" || exit 1
    if [ "$CODEX_HOME" = "$HOME/.codex" ]; then
        case "$*" in
            "plugin marketplace list --json")
                echo '{"marketplaces":[
                    {"name":"workspace","root":"/Local Plugins","marketplaceSource":{"sourceType":"git"}},
                    {"name":"openai-primary-runtime","root":"/Runtime","marketplaceSource":{"sourceType":"local"}},
                    {"name":"openai-bundled","root":"/Bundled","marketplaceSource":{"sourceType":"local"}},
                    {"name":"openai-curated-remote","root":"/Apps","marketplaceSource":{"sourceType":"local"}},
                    {"name":"cloud","root":"/Cache","marketplaceSource":{"sourceType":"remote"}}
                ]}' ;;
            "plugin list --marketplace workspace --json")
                echo '{"installed":[
                    {"pluginId":"reports@workspace","marketplaceName":"workspace","enabled":true,"source":{"source":"local"}},
                    {"pluginId":"disabled@workspace","marketplaceName":"workspace","enabled":false,"source":{"source":"local"}},
                    {"pluginId":"app@workspace","marketplaceName":"workspace","enabled":true,"source":{"source":"remote"}}
                ]}' ;;
            "plugin list --marketplace openai-primary-runtime --json")
                echo '{"installed":[{"pluginId":"pdf@openai-primary-runtime","marketplaceName":"openai-primary-runtime","enabled":true,"source":{"source":"local"}}]}' ;;
            *) exit 1 ;;
        esac
    else
        case "$2" in
            marketplace) echo "$4" >> "$CODEX_HOME/setup" ;;
            add) echo "$5" >> "$CODEX_HOME/setup" ;;
            *) exit 1 ;;
        esac
    fi
    """#)
    let profile = try store.profileForSignIn()
    let launch = try store.prepareLaunch(for: profile)
    #expect(launch.pluginFailures.isEmpty)
    let record = profile.core.appending(path: "setup")
    let installed = try String(contentsOf: record, encoding: .utf8)
    #expect(installed.split(separator: "\n") == ["/Local Plugins", "reports@workspace", "/Runtime", "pdf@openai-primary-runtime"])
    try fixture.files.removeItem(at: record)
    _ = try store.prepareLaunch(for: profile)
    #expect(!fixture.files.fileExists(atPath: record.path))
    #expect(!fixture.files.fileExists(atPath: profile.core.appending(path: "auth.json").path))
}

@Test func pluginFailureStillPreparesLaunch() throws {
    let fixture = try ProfileFixture()
    defer { fixture.cleanUp() }
    try fixture.replaceBackend(with: "#!/bin/sh\nexit 1\n")
    let profile = try fixture.store.profileForSignIn()
    let launch = try fixture.store.prepareLaunch(for: profile)
    #expect(!launch.pluginFailures.isEmpty)
    #expect(launch.environment["CODEX_HOME"] == profile.core.path)
    #expect(try fixture.store.prepareLaunch(for: fixture.store.defaultProfile).pluginFailures.isEmpty)
}

@Test func nativeServerKeepsDesktopParentAndProfileCredentials() throws {
    let fixture = try ProfileFixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    let managed = try store.profileForSignIn()
    for profile in [store.defaultProfile, managed] {
        let launch = try store.prepareLaunch(for: profile)
        let path = try #require(launch.environment["CODEX_CLI_PATH"])
        // A prior helper may still be installed during an upgrade. Never invoke it.
        let script = try String(contentsOfFile: path, encoding: .utf8)
        #expect(!script.contains("ProfileBridge"))
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.environment = [
            "OPENAI_API_KEY": "test", "CODEX_API_KEY": "test", "CODEX_ACCESS_TOKEN": "test",
            "EXPECTED_PARENT": String(ProcessInfo.processInfo.processIdentifier),
            "EXPECTED_CREDENTIALS": profile.isDefault ? "xxx" : "",
        ]
        process.arguments = ["-c", "argument with spaces", "app-server", "--analytics-default-enabled"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}

@Test func displaysOnlyTheAccountIdentityFromLocalSignInMetadata() throws {
    let claims = Data(#"{"email":"person@example.com","picture":"https://example.com/avatar.png"}"#.utf8)
        .base64EncodedString().replacingOccurrences(of: "=", with: "")
    let data = try JSONSerialization.data(withJSONObject: [
        "auth_mode": "chatgpt",
        "tokens": ["id_token": "unused.\(claims).unused", "refresh_token": "unused"],
    ])
    #expect(AccountIdentity.decode(data) == .chatGPT(
        email: "person@example.com",
        picture: URL(string: "https://example.com/avatar.png")
    ))
    #expect(AccountIdentity.decode(Data(#"{"tokens":{"id_token":"incomplete"}}"#.utf8)) == .savedSignIn)
}

private struct ProfileFixture {
    let files = FileManager.default
    let root: URL
    let store: ProfileStore

    init() throws {
        root = files.temporaryDirectory.appending(path: "chatgpt-profiles-\(UUID())")
        let app = root.appending(path: "Test's ChatGPT.app")
        let backend = app.appending(path: "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        let shared = root.appending(path: ".codex")

        try files.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data().write(to: shared.appending(path: "state_5.sqlite"))
        try files.createDirectory(at: backend.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
        #!/bin/sh
        test "$PPID" = "$EXPECTED_PARENT" &&
            test "${OPENAI_API_KEY+x}${CODEX_API_KEY+x}${CODEX_ACCESS_TOKEN+x}" = "$EXPECTED_CREDENTIALS" &&
            test "$#" = 4 && test "$1" = '-c' && test "$2" = 'argument with spaces' &&
            test "$3" = 'app-server' && test "$4" = '--analytics-default-enabled'

        """.utf8).write(to: backend)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backend.path)
        store = ProfileStore(home: root, application: app)
    }

    func replaceBackend(with script: String) throws {
        let cli = store.application.appending(path: "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        try Data(script.utf8).write(to: cli)
    }

    func cleanUp() {
        try? files.removeItem(at: root)
    }
}
