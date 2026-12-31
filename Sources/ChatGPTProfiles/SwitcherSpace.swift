import AppKit

/// The Dock presents ⌘Tab in an auxiliary Space. Even a high NSWindow level
/// in the desktop Space can end up underneath the switcher’s blur.
@MainActor
final class SwitcherSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, UInt32, CFDictionary) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Void
    private typealias Add = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias Visibility = @convention(c) (Int32, CFArray) -> Void
    private typealias Destroy = @convention(c) (Int32, UInt64) -> Void

    private let connection: Int32
    private let create: Create
    private let setLevel: SetLevel
    private let add: Add
    private let show: Visibility
    private let hide: Visibility
    private let destroy: Destroy
    private var space: UInt64 = 0
    private var windows: Set<Int> = []

    init?() {
        let handle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let main = dlsym(handle, "CGSMainConnectionID"),
              let create = dlsym(handle, "CGSSpaceCreate"),
              let setLevel = dlsym(handle, "CGSSpaceSetAbsoluteLevel"),
              let add = dlsym(handle, "CGSAddWindowsToSpaces"),
              let show = dlsym(handle, "CGSShowSpaces"),
              let hide = dlsym(handle, "CGSHideSpaces"),
              let destroy = dlsym(handle, "CGSSpaceDestroy") else { return nil }
        connection = unsafeBitCast(main, to: Connection.self)()
        self.create = unsafeBitCast(create, to: Create.self)
        self.setLevel = unsafeBitCast(setLevel, to: SetLevel.self)
        self.add = unsafeBitCast(add, to: Add.self)
        self.show = unsafeBitCast(show, to: Visibility.self)
        self.hide = unsafeBitCast(hide, to: Visibility.self)
        self.destroy = unsafeBitCast(destroy, to: Destroy.self)
    }

    func present(_ panels: [NSPanel]) {
        let ids = Set(panels.map(\.windowNumber).filter { $0 > 0 })
        guard !ids.isEmpty, ids != windows else { return }
        if space == 0 {
            let options = ["type": 3, "uuid": UUID().uuidString] as CFDictionary
            space = create(connection, 1, options)
            guard space != 0 else { return }
            setLevel(connection, space, 1)
        }
        let spaces = [NSNumber(value: space)] as CFArray
        add(connection, ids.map { NSNumber(value: $0) } as CFArray, spaces)
        show(connection, spaces)
        windows = ids
    }

    func dismiss() {
        guard space != 0 else { return }
        hide(connection, [NSNumber(value: space)] as CFArray)
        destroy(connection, space)
        space = 0
        windows.removeAll()
    }
}
