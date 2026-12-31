import Foundation
import SQLite3

enum DockStyle: String {
    case chatGPT = "app-default"
    case codex = "codex-system"
    case space = "space-system"

    var imageName: String {
        switch self {
        case .chatGPT: "icon-chatgpt.png"
        case .codex: "icon-codex-light.png"
        case .space: "icon-space-light.png"
        }
    }

    private static let key = "dock-icon-preference"

    static func read(in directory: URL) -> Self {
        let url = directory.appending(path: ".codex-global-state.sqlite")
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        if sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let query = "SELECT value FROM settings WHERE scope='global' AND key='dock-icon-preference'"
            if sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
               sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0),
               let name = try? JSONDecoder().decode(String.self, from: Data(String(cString: text).utf8)) {
                return Self(rawValue: name) ?? .chatGPT
            }
        }
        let json = directory.appending(path: ".codex-global-state.json")
        guard let data = try? Data(contentsOf: json),
              let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = state[key] as? String else { return .chatGPT }
        return Self(rawValue: name) ?? .chatGPT
    }

    static func seed(in directory: URL, index: Int) {
        let styles: [Self] = [.chatGPT, .codex, .space]
        let style = styles[index % styles.count]
        let json = directory.appending(path: ".codex-global-state.json")
        let url = directory.appending(path: ".codex-global-state.sqlite")
        if FileManager.default.fileExists(atPath: url.path) {
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return }
            let insert = """
                INSERT OR IGNORE INTO settings(scope, key, value)
                VALUES('global', 'dock-icon-preference', '"\(style.rawValue)"')
                """
            sqlite3_exec(database, insert, nil, nil, nil)
        } else if let data = try? JSONEncoder().encode([key: style.rawValue]) {
            // Older versions import this file when creating the SQLite store.
            try? data.write(to: json, options: .withoutOverwriting)
        }
    }
}
