import Foundation
import ReleaseChannel

/// Desktop sends an ordinary thread/resume for Retry. Require two writer errors
/// for the same thread and owner, with the second request sent after the first error.
final class RetryHandoff: @unchecked Sendable {
    private enum ID: Hashable, Decodable {
        case string(String), number(Int64)
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let string = try? value.decode(String.self) { self = .string(string) }
            else { self = .number(try value.decode(Int64.self)) }
        }
    }

    private struct Resume: Decodable {
        struct Params: Decodable { let threadId: UUID }
        let method: String
        let id: ID
        let params: Params
    }

    private struct Reply: Decodable {
        struct Failure: Decodable { let message: String }
        let id: ID
        let method: String?
        let error: Failure?
    }

    private struct Conflict {
        let owner: pid_t
        let expires = ContinuousClock.now + .seconds(300)
    }

    private struct Attempt {
        let thread: UUID
        let previousOwner: pid_t?
        let retry: Data?
        let expires = ContinuousClock.now + .seconds(60)
    }

    private let locks: WriterLocks
    private let ownServer: pid_t
    private let state = NSLock()
    private var attempts: [ID: Attempt] = [:]
    private var conflicts: [UUID: Conflict] = [:]
    private var transferring: Set<UUID> = []
    private let resumeMarker = Data("resume".utf8)

    init(home: URL, server: pid_t) {
        locks = WriterLocks(home: home)
        ownServer = server
    }

    func observe(_ line: Data) {
        guard line.count <= 1_048_576, line.range(of: resumeMarker) != nil,
              let request = try? JSONDecoder().decode(Resume.self, from: line),
              request.method == "thread/resume" else { return }
        state.withLock {
            attempts = attempts.filter { $0.value.expires > .now }
            conflicts = conflicts.filter { $0.value.expires > .now }
            let id = request.params.threadId
            let previous = conflicts[id]?.owner
            attempts[request.id] = Attempt(thread: id, previousOwner: previous, retry: previous == nil ? nil : line)
        }
    }

    /// Return true only if we take responsibility for replying to this request.
    /// All other frames keep flowing while the other server unloads the thread.
    func handle(_ line: Data, completion: @escaping @Sendable (Data?) -> Void) -> Bool {
        guard state.withLock({ !attempts.isEmpty }),
              let reply = try? JSONDecoder().decode(Reply.self, from: line), reply.method == nil,
              let attempt = state.withLock({ attempts.removeValue(forKey: reply.id) }) else { return false }
        let thread = attempt.thread
        guard let message = reply.error?.message.lowercased(),
              message.contains("already has an active writer") || message.contains("already has a live local writer"),
              message.contains(thread.uuidString.lowercased()),
              let owner = try? locks.owners()[thread], owner != ownServer,
              ReleaseChannel(server: owner).available else {
            state.withLock { conflicts[thread] = nil }
            return false
        }
        let transfer = state.withLock {
            let previous = conflicts[thread]
            conflicts[thread] = Conflict(owner: owner)
            return attempt.previousOwner == owner && previous?.owner == owner &&
                attempt.expires > .now && transferring.insert(thread).inserted
        }
        guard transfer, let retry = attempt.retry else { return false }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let released = release(thread, from: owner)
            state.withLock {
                transferring.remove(thread)
                if released { conflicts[thread] = nil }
            }
            // Replay only once, directly to the local child, with the original RPC ID.
            completion(released ? retry : nil)
        }
        return true
    }

    private func release(_ thread: UUID, from owner: pid_t) -> Bool {
        guard ReleaseChannel(server: owner).request(thread) == .requested else { return false }
        let deadline = ContinuousClock.now + .seconds(4)
        repeat {
            Thread.sleep(forTimeInterval: 0.1)
            guard let writers = try? locks.owners() else { return false }
            guard let current = writers[thread] else { return true }
            if current != owner { return false }
        } while ContinuousClock.now < deadline
        return false
    }
}
