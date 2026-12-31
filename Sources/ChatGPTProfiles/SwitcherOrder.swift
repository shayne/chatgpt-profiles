import AppKit

/// The Dock's switcher exposes buttons with titles and frames, but no process IDs.
/// Ask Launch Services for the same front-to-back order the Dock reads at open.
/// If the private functions change, skip ambiguous badges instead of guessing.
enum SwitcherOrder {
    private typealias CopyOrder = @convention(c) (Int32, UInt32) -> Unmanaged<CFArray>?
    private typealias CopyValue = @convention(c) (Int32, AnyObject, CFString) -> Unmanaged<CFTypeRef>?

    static func current() -> [pid_t?] {
        let handle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let order = dlsym(handle, "_LSCopyApplicationArrayInFrontToBackOrder"),
              let item = dlsym(handle, "_LSCopyApplicationInformationItem") else { return [] }
        let copyOrder = unsafeBitCast(order, to: CopyOrder.self)
        let copyValue = unsafeBitCast(item, to: CopyValue.self)
        guard let entries = copyOrder(-2, 1)?.takeRetainedValue() else { return [] }
        return (entries as NSArray).map {
            copyValue(-2, $0 as AnyObject, "pid" as CFString)?.takeRetainedValue() as? pid_t
        }
    }

    static func match(order: [pid_t?], count: Int, indices: [Int], accounts: Set<pid_t>) -> [pid_t: Int] {
        guard !indices.isEmpty, accounts.count == indices.count else { return [:] }
        if accounts.count == 1, let only = accounts.first { return [only: indices[0]] }
        guard order.count == count else { return [:] }
        var matches: [pid_t: Int] = [:]
        for index in indices {
            guard order.indices.contains(index), let pid = order[index],
                  accounts.contains(pid), matches[pid] == nil else { return [:] }
            matches[pid] = index
        }
        return matches
    }
}
