import Darwin
import Foundation
import ReleaseChannel
import SQLite3

struct HeldThread: Identifiable, Sendable {
    let id: UUID
    let server: pid_t
    let account: String
    let title: String
    let project: String
    let updated: Int64

    var canRelease: Bool { ReleaseChannel(server: server).available }
}

enum ReleaseError: LocalizedError {
    case inventory, reopen, busy, failed, stillHeld

    var errorDescription: String? {
        switch self {
        case .inventory: "Couldn’t read the local thread list. Try again."
        case .reopen: "When your work is finished, quit this account’s ChatGPT app once and reopen it from ChatGPT Profiles to enable releases."
        case .busy: "This thread is still running. Wait for it to finish, then try again."
        case .failed: "ChatGPT couldn’t release this thread. Check the original account and try again."
        case .stillHeld: "Another window may still have this thread open. Close it on any connected devices, then try opening it in the other account."
        }
    }
}

struct ThreadRelease: Sendable {
    var home = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex")

    private func writers() throws -> [UUID: pid_t] {
        try WriterLocks(home: home).owners()
    }

    private func account(for server: pid_t, accounts: [pid_t: String]) -> String? {
        var pid = server
        for _ in 0..<6 {
            if let account = accounts[pid] { return account }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }

    func list(accounts: [pid_t: String]) throws -> (rows: [HeldThread], needsRelaunch: [String]) {
        let servers = try WriterLocks(home: home).servers()
        let ready = Set(servers.compactMap { pid in
            ReleaseChannel(server: pid).available ? account(for: pid, accounts: accounts) : nil
        })
        let missing = Set(accounts.values).subtracting(ready).sorted()
        let owners = try writers()
        if owners.isEmpty { return ([], missing) }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(home.appending(path: "state_5.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
        else { throw ReleaseError.inventory }
        sqlite3_busy_timeout(db, 1000)
        let sql = """
            SELECT coalesce(nullif(name,''),nullif(title,''),'Untitled'), cwd, updated_at
            FROM threads WHERE id = ? AND archived = 0
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw ReleaseError.inventory }
        var rows = [HeldThread]()
        for (id, server) in owners {
            guard let account = account(for: server, accounts: accounts) else { continue }
            defer { sqlite3_reset(statement) }
            sqlite3_bind_text(statement, 1, id.uuidString.lowercased(), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let title = String(cString: sqlite3_column_text(statement, 0))
                let cwd = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
                rows.append(HeldThread(id: id, server: server, account: account, title: title,
                                       project: (cwd as NSString).lastPathComponent,
                                       updated: sqlite3_column_int64(statement, 2)))
            case SQLITE_DONE: continue
            default: throw ReleaseError.inventory
            }
        }
        return (rows.sorted { $0.updated > $1.updated }, missing)
    }

    func release(_ thread: HeldThread) async throws {
        guard try writers()[thread.id] == thread.server else { throw ReleaseError.failed }
        let channel = ReleaseChannel(server: thread.server)
        switch channel.request(thread.id) {
        case .busy: throw ReleaseError.busy
        case .unavailable: throw ReleaseError.reopen
        case .failed: throw ReleaseError.failed
        case .requested, .notSubscribed: break
        }
        for delay in [400, 700, 800, 1000, 1500] {
            try await Task.sleep(for: .milliseconds(delay))
            if try writers()[thread.id] == nil { return }
        }
        throw ReleaseError.stillHeld
    }
}
