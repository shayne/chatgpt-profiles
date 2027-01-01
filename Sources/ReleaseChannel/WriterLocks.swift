import Darwin
import Foundation

/// Only open descriptors count. Codex leaves empty .lock files behind when it exits.
public struct WriterLocks: Sendable {
    private let directory: String

    public init(home: URL) {
        let folder = home.appending(path: "thread-writer-locks").path
        // Match the kernel's full path, including /private on temporary volumes.
        if let resolved = realpath(folder, nil) {
            directory = String(cString: resolved) + "/"
            free(resolved)
        } else {
            directory = folder + "/"
        }
    }

    public func servers() throws -> [pid_t] {
        let kind = UInt32(PROC_UID_ONLY)
        let size = MemoryLayout<pid_t>.stride
        let capacity = proc_listpids(kind, getuid(), nil, 0)
        guard capacity > 0 else { throw CocoaError(.fileReadUnknown) }
        var pids = [pid_t](repeating: 0, count: Int(capacity) / size + 128)
        let bytes = proc_listpids(kind, getuid(), &pids, Int32(pids.count * size))
        guard bytes > 0 else { throw CocoaError(.fileReadUnknown) }
        return pids.prefix(Int(bytes) / size).filter { pid in
            var name = [CChar](repeating: 0, count: 64)
            guard pid > 0, proc_name(pid, &name, 64) > 0 else { return false }
            return name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) == "codex" }
        }
    }

    public func owners() throws -> [UUID: pid_t] {
        var result = [UUID: pid_t]()
        for pid in try servers() {
            for id in threads(heldBy: pid) { result[id] = pid }
        }
        return result
    }

    private func threads(heldBy pid: pid_t) -> [UUID] {
        let capacity = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard capacity > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(capacity) / stride + 64)
        let count = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard count > 0 else { return [] }
        var ids = [UUID]()
        for fd in fds.prefix(Int(count) / stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            if path.hasPrefix(directory), path.hasSuffix(".lock"),
               let id = UUID(uuidString: String(path.dropFirst(directory.count).dropLast(5))) {
                ids.append(id)
            }
        }
        return ids
    }
}
