import Darwin
import Foundation
import ReleaseChannel

// Preserve desktop JSON lines byte-for-byte. Private replies are identified by
// a fresh per-process prefix. No transcripts are logged.
final class Bridge: @unchecked Sendable {
    let input = Pipe()
    let output = Pipe()
    private let writer = NSLock()
    private let desktopWriter = NSLock()
    private let response = NSCondition()
    private let prefix = "profiles-\(UUID().uuidString)-"
    private let marker: Data
    init() { marker = Data(prefix.utf8) }
    private var waiting: String?
    private var result: String?

    func forward(_ line: Data) {
        writer.withLock { try? input.fileHandleForWriting.write(contentsOf: line) }
    }

    private func sendToDesktop(_ line: Data) {
        desktopWriter.withLock { try? FileHandle.standardOutput.write(contentsOf: line) }
    }

    func deliver(_ line: Data, handoff: FirstOpenHandoff) {
        if line.range(of: marker) != nil,
           let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
           let id = json["id"] as? String, id.hasPrefix(prefix), json["method"] == nil {
            response.lock()
            defer { response.unlock() }
            if waiting == id {
                let value = json["result"] as? [String: Any]
                let thread = value?["thread"] as? [String: Any]
                let status = thread?["status"] as? [String: Any]
                result = (status?["type"] as? String) ?? (value?["status"] as? String) ?? "error"
                waiting = nil
                response.signal()
            }
            return
        }
        let deferred = handoff.handle(line) { [self] retry in
            if let retry { forward(retry) }
            else { sendToDesktop(line) }
        }
        if !deferred { sendToDesktop(line) }
    }

    // The control socket serves one request at a time. Never hold the response
    // condition while writing to the child: stdout may need draining first.
    private func call(_ method: String, _ thread: UUID) -> String? {
        let id = prefix + UUID().uuidString
        let line = #"{"id":"\#(id)","method":"\#(method)","params":{"threadId":"\#(thread.uuidString.lowercased())"}}"# + "\n"
        response.withLock { waiting = id; result = nil }
        forward(Data(line.utf8))
        response.lock()
        defer { response.unlock() }
        let limit = Date().addingTimeInterval(3)
        while waiting == id {
            if !response.wait(until: limit) { waiting = nil; return nil }
        }
        return result
    }

    func release(_ thread: UUID) -> ReleaseResult {
        switch call("thread/read", thread) {
        case "active": return .busy
        case "idle":
            // Unsubscribing never interrupts a turn, even if one started during the check.
            switch call("thread/unsubscribe", thread) {
            case "unsubscribed": return .requested
            case "notSubscribed": return .notSubscribed
            default: return .failed
            }
        default: return .failed
        }
    }
}

func relay(_ fd: Int32, _ consume: (Data) -> Void) {
    var bytes = [UInt8](repeating: 0, count: 65536)
    var line = Data()
    while true {
        let n = read(fd, &bytes, bytes.count)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { return }
        var start = 0
        while let end = bytes[start..<n].firstIndex(of: 10) {
            line.append(contentsOf: bytes[start...end])
            autoreleasepool { consume(line) }
            line.removeAll(keepingCapacity: false)
            start = end + 1
        }
        line.append(contentsOf: bytes[start..<n])
    }
}

guard CommandLine.arguments.count > 2 else { exit(EX_USAGE) }
let bridge = Bridge()
let child = Process()
child.executableURL = URL(filePath: CommandLine.arguments[1])
child.arguments = Array(CommandLine.arguments.dropFirst(2)) + ["-c", "thread_unload_delay_secs=1"]
child.standardInput = bridge.input
child.standardOutput = bridge.output
try child.run()
signal(SIGPIPE, SIG_IGN)
let channel = ReleaseChannel(server: child.processIdentifier)
let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(filePath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex")
let handoff = FirstOpenHandoff(home: home, server: child.processIdentifier)
DispatchQueue.global().async { channel.serve(bridge.release) }
DispatchQueue.global().async {
    relay(STDIN_FILENO) { line in
        handoff.observe(line)
        bridge.forward(line)
    }
    try? bridge.input.fileHandleForWriting.close()
}
relay(bridge.output.fileHandleForReading.fileDescriptor) { bridge.deliver($0, handoff: handoff) }
child.waitUntilExit()
channel.remove()
exit(child.terminationStatus)
