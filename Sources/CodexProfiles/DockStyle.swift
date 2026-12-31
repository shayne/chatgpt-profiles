import Foundation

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

    static func forProfile(at index: Int) -> Self {
        let styles: [Self] = [.chatGPT, .codex, .space]
        return styles[index % styles.count]
    }

    static func read(in directory: URL) -> Self {
        let config = directory.appending(path: "config.toml")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { return .chatGPT }
        var inDesktop = false
        for line in text.split(whereSeparator: \.isNewline) {
            let setting = line.trimmingCharacters(in: .whitespaces)
            if setting.hasPrefix("[") {
                inDesktop = setting.hasPrefix("[desktop]")
            } else if inDesktop, let match = setting.firstMatch(of: /^dock-icon-preference\s*=\s*["']([^"']+)["']/) {
                return Self(rawValue: String(match.1)) ?? .chatGPT
            }
        }
        return .chatGPT
    }
}
