import Foundation

/// Seed a newly created Codex home from installed plugins on this Mac.
/// Use scoped marketplace queries. The unfiltered list also contacts online catalogs.
struct LocalPlugins {
    let backend: URL
    let source: URL
    let destination: URL

    private struct Catalog: Decodable {
        struct Market: Decodable {
            struct Source: Decodable { let sourceType: String }
            let name: String
            let root: String
            let marketplaceSource: Source?

            var isLocal: Bool {
                // ChatGPT builds its own bundled catalog in each profile.
                guard !["openai-bundled", "openai-curated", "openai-curated-remote",
                        "created-by-me-remote"].contains(name), root.hasPrefix("/") else { return false }
                switch marketplaceSource?.sourceType {
                case "local", "git": return true
                case nil: return name == "personal"
                default: return false
                }
            }
        }
        let marketplaces: [Market]
    }

    private struct Inventory: Decodable {
        struct Plugin: Decodable {
            struct Source: Decodable { let source: String }
            let pluginId: String
            let marketplaceName: String
            let enabled: Bool
            let source: Source
        }
        let installed: [Plugin]
    }

    /// A missing or stale marketplace shouldn't keep someone from signing in.
    func install() -> [String] {
        let deadline = ContinuousClock.now + .seconds(12)
        func run(_ home: URL, _ arguments: String...) throws -> Data {
            try command(home, arguments, deadline: deadline)
        }
        let decoder = JSONDecoder()
        guard let listing = try? run(source, "marketplace", "list", "--json"),
              let catalog = try? decoder.decode(Catalog.self, from: listing)
        else { return ["Local plugin catalog"] }

        var failures: [String] = []
        for market in catalog.marketplaces where market.isLocal {
            do {
                let data = try run(source, "list", "--marketplace", market.name, "--json")
                let inventory = try decoder.decode(Inventory.self, from: data)
                let plugins = inventory.installed.filter {
                    $0.enabled && $0.source.source == "local" && $0.marketplaceName == market.name
                }
                guard !plugins.isEmpty else { continue }
                // Register the on-disk checkout even for Git sources. Never clone
                // a repository or pass a remote URL to the new account.
                if market.marketplaceSource != nil {
                    _ = try run(destination, "marketplace", "add", market.root, "--json")
                }
                for plugin in plugins {
                    do { _ = try run(destination, "add", "--json", "--", plugin.pluginId) }
                    catch { failures.append(plugin.pluginId) }
                }
            } catch {
                failures.append(market.name)
            }
        }
        return failures
    }

    private func command(_ home: URL, _ arguments: [String], deadline: ContinuousClock.Instant) throws -> Data {
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { throw CocoaError(.executableLoad) }
        let process = Process()
        process.executableURL = backend
        process.arguments = ["plugin"] + arguments
        process.currentDirectoryURL = source.deletingLastPathComponent()
        process.environment = [
            "HOME": source.deletingLastPathComponent().path,
            "CODEX_HOME": home.path,
            "CODEX_SQLITE_HOME": home.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "GIT_TERMINAL_PROMPT": "0",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        let seconds = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
        DispatchQueue.global().asyncAfter(deadline: .now() + min(seconds, 4), execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        return data
    }
}
