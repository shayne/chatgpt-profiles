import Foundation
import ReleaseChannel

/// Only a normal desktop open can request a handoff. The host also issues
/// __slingshot_backend_notification_thread_resume__ requests in the background.
final class FirstOpenHandoff: @unchecked Sendable {
    private struct Resume: Decodable {
        struct Params: Decodable { let threadId: UUID }
        let method: String
        let id: String
        let params: Params
    }

    private struct Reply: Decodable {
        struct Failure: Decodable { let message: String }
        let id: String
        let method: String?
        let error: Failure?
    }

    private struct Attempt {
        let thread: UUID
        let owner: pid_t
        let request: Data
        let expires = ContinuousClock.now + .seconds(60)
    }

    private let locks: WriterLocks
    private let ownServer: pid_t
    private let state = NSLock()
    private var attempts: [String: Attempt] = [:]
    private var transferring: Set<UUID> = []
    private let resumeMarker = Data("resume".utf8)

    init(home: URL, server: pid_t) {
        locks = WriterLocks(home: home)
        ownServer = server
    }

    private func owner(_ id: UUID) -> pid_t? {
        guard let pid = try? locks.owners()[id], pid != ownServer,
              ReleaseChannel(server: pid).available else { return nil }
        return pid
    }

    func observe(_ line: Data) {
        guard line.count <= 1_048_576, line.range(of: resumeMarker) != nil,
              let request = try? JSONDecoder().decode(Resume.self, from: line),
              request.method == "thread/resume", request.id.hasPrefix("thread/resume:"),
              let pid = owner(request.params.threadId) else { return }
        state.withLock {
            attempts = attempts.filter { $0.value.expires > .now }
            attempts[request.id] = Attempt(thread: request.params.threadId, owner: pid, request: line)
        }
    }

    /// Keep the desktop stream moving while the old owner unloads. Replay once,
    /// directly to the original child. Other errors go through untouched.
    func handle(_ line: Data, completion: @escaping @Sendable (Data?) -> Void) -> Bool {
        guard state.withLock({ !attempts.isEmpty }),
              let reply = try? JSONDecoder().decode(Reply.self, from: line), reply.method == nil,
              let attempt = state.withLock({ attempts.removeValue(forKey: reply.id) }),
              attempt.expires > .now, let message = reply.error?.message.lowercased() else { return false }
        let id = attempt.thread.uuidString.lowercased()
        guard message == "thread \(id) already has an active writer" ||
              message == "thread \(id) already has a live local writer" else { return false }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            completion(release(attempt.thread, from: attempt.owner) ? attempt.request : nil)
        }
        return true
    }

    private func release(_ thread: UUID, from source: pid_t) -> Bool {
        guard state.withLock({ transferring.insert(thread).inserted }) else { return false }
        defer { state.withLock { _ = transferring.remove(thread) } }
        guard owner(thread) == source,
              ReleaseChannel(server: source).request(thread) == .requested else { return false }
        let deadline = ContinuousClock.now + .seconds(4)
        repeat {
            Thread.sleep(forTimeInterval: 0.1)
            guard let writers = try? locks.owners() else { return false }
            guard let current = writers[thread] else { return true }
            if current != source { return false }
        } while ContinuousClock.now < deadline
        return false
    }
}
