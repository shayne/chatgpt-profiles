import Foundation
import Testing
@testable import CodexProfiles

@Test func sharedLaunchSeparatesSignInAndReadsTheCanonicalThreadStore() throws {
    let fixture = try ProfileFixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    let first = try store.profileForSignIn()
    let launch = try store.prepareLaunch(for: first)
    #expect(DockStyle.read(in: first.core) == .codex)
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
    let second = try store.profileForSignIn()
    let secondLaunch = try store.prepareLaunch(for: second)
    #expect(DockStyle.read(in: second.core) == .space)
    #expect(first != second)
    #expect(secondLaunch.environment["CODEX_SQLITE_HOME"] == launch.environment["CODEX_SQLITE_HOME"])
    #expect(secondLaunch.environment["CODEX_HOME"] != launch.environment["CODEX_HOME"])
    #expect(secondLaunch.environment["CODEX_ELECTRON_USER_DATA_PATH"] != launch.environment["CODEX_ELECTRON_USER_DATA_PATH"])
    try Data(#"{"auth_mode":"apikey"}"#.utf8).write(to: second.core.appending(path: "auth.json"))
    let third = try store.profileForSignIn()
    _ = try store.prepareLaunch(for: third)
    #expect(Set(try store.profiles().map(\.id)) == [store.defaultProfile.id, first.id, second.id, third.id])

    let process = Process()
    process.executableURL = URL(filePath: try #require(launch.environment["CODEX_CLI_PATH"]))
    process.environment = [
        "OPENAI_API_KEY": "test", "CODEX_API_KEY": "test", "CODEX_ACCESS_TOKEN": "test",
    ]
    process.arguments = ["argument with spaces"]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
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
        root = files.temporaryDirectory.appending(path: "codex-profiles-\(UUID())")
        let app = root.appending(path: "Test's ChatGPT.app")
        let backend = app.appending(path: "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        let shared = root.appending(path: ".codex")

        try files.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data().write(to: shared.appending(path: "state_5.sqlite"))
        try files.createDirectory(at: backend.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
        #!/bin/sh
        test -z "${OPENAI_API_KEY+x}${CODEX_API_KEY+x}${CODEX_ACCESS_TOKEN+x}" &&
            test "$1" = 'argument with spaces'

        """.utf8).write(to: backend)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backend.path)
        store = ProfileStore(home: root, application: app)
    }

    func cleanUp() {
        try? files.removeItem(at: root)
    }
}
