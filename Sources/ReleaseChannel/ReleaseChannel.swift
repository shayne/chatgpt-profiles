import Darwin
import Foundation

public enum ReleaseResult: UInt8, Sendable {
    case requested, busy, unavailable, failed, notSubscribed
}

/// Only a UUID and one result byte cross this socket. Never expose the server's RPC interface.
public struct ReleaseChannel: Sendable {
    private let path: String

    public init(server: pid_t) {
        // Use the user's private Darwin temp directory, independent of the shell's TMPDIR.
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let count = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        let directory = count > 1 ? String(decoding: bytes.prefix(Int(count) - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
        path = directory.isEmpty ? "" : directory + "chatgpt-profiles-\(server).sock"
    }

    public var available: Bool { FileManager.default.fileExists(atPath: path) }

    private func endpoint(listening: Bool) -> Int32 {
        var addr = sockaddr_un()
        let name = Array(path.utf8) + [0]
        guard !path.isEmpty, name.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return -1 }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: name) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        let length = socklen_t(addr.sun_len)
        let status = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                listening ? bind(fd, $0, length) : connect(fd, $0, length)
            }
        }
        guard status == 0 else { close(fd); return -1 }
        return fd
    }

    private func configure(_ fd: Int32, seconds: Int) -> Bool {
        var uid: uid_t = 0, gid: gid_t = 0
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        var enabled: Int32 = 1
        return getpeereid(fd, &uid, &gid) == 0 && uid == getuid()
            && setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0
            && setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, 4) == 0
    }

    public func request(_ thread: UUID) -> ReleaseResult {
        let client = endpoint(listening: false)
        guard client >= 0 else { return .unavailable }
        defer { close(client) }
        var id = thread.uuid
        var reply: UInt8 = 0
        guard configure(client, seconds: 9),
              send(client, &id, 16, 0) == 16, recv(client, &reply, 1, 0) == 1 else { return .failed }
        return ReleaseResult(rawValue: reply) ?? .failed
    }

    public func serve(_ release: @Sendable (UUID) -> ReleaseResult) {
        unlink(path)
        let server = endpoint(listening: true)
        guard server >= 0 else { return }
        defer { close(server); unlink(path) }
        guard chmod(path, 0o600) == 0, listen(server, 4) == 0 else { return }
        while true {
            let client = accept(server, nil, nil)
            guard client >= 0 else { if errno == EINTR { continue }; return }
            defer { close(client) }
            var id = UUID().uuid
            guard configure(client, seconds: 1), recv(client, &id, 16, MSG_WAITALL) == 16 else { continue }
            var reply = release(UUID(uuid: id)).rawValue
            _ = send(client, &reply, 1, 0)
        }
    }

    public func remove() { unlink(path) }
}
