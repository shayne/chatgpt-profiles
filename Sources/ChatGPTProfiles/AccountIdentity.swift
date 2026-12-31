import Foundation

enum AccountIdentity: Equatable {
    case chatGPT(email: String, picture: URL?)
    case apiKey
    case savedSignIn
    case signedOut

    var label: String {
        switch self {
        case let .chatGPT(email, _): email
        case .apiKey: "API key"
        case .savedSignIn: "ChatGPT account"
        case .signedOut: "Sign in to ChatGPT"
        }
    }

    var picture: URL? {
        guard case let .chatGPT(_, picture) = self else { return nil }
        return picture
    }

    var initial: String? {
        guard case let .chatGPT(email, _) = self else { return nil }
        return email.first.map { String($0).uppercased() }
    }

    static func read(from file: URL) -> Self {
        guard let data = try? Data(contentsOf: file) else {
            return FileManager.default.fileExists(atPath: file.path) ? .savedSignIn : .signedOut
        }
        return decode(data)
    }

    static func decode(_ data: Data) -> Self {
        guard let auth = try? JSONDecoder().decode(AuthSnapshot.self, from: data) else { return .savedSignIn }
        if auth.mode?.lowercased() == "apikey" { return .apiKey }
        guard let token = auth.tokens?.idToken,
              let claims = Claims.read(from: token),
              let email = claims.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty
        else { return .savedSignIn }
        return .chatGPT(email: email, picture: claims.pictureURL)
    }
}

private struct AuthSnapshot: Decodable {
    struct Tokens: Decodable {
        let idToken: String?

        enum CodingKeys: String, CodingKey {
            case idToken = "id_token"
        }
    }

    let mode: String?
    let tokens: Tokens?

    enum CodingKeys: String, CodingKey {
        case mode = "auth_mode"
        case tokens
    }
}

private struct Claims: Decodable {
    let email: String?
    let picture: String?

    var pictureURL: URL? {
        guard let picture, let url = URL(string: picture), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil
        else { return nil }
        return url
    }

    static func read(from token: String) -> Self? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else { return nil }
        var payload = segments[1].replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
