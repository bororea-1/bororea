import AppKit

/// Private SkyLight calls that put a window into a space shown above the lock screen.
/// Not public API — may break on future macOS updates. Every call is looked up at runtime
/// (dlsym), nothing is force-unwrapped, and a failure returns false so the caller can carry
/// on without the overlay (see LockOverlay in Safety.swift).
enum SkyLight {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, UnsafeRawPointer?) -> UInt64
    private typealias SpaceSetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private static func sym<T>(_ name: String, as: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    private static var space: UInt64 = 0

    @discardableResult
    static func moveToLockScreen(_ window: NSWindow) -> Bool {
        guard let main = sym("SLSMainConnectionID", as: MainConnection.self),
              let create = sym("SLSSpaceCreate", as: SpaceCreate.self),
              let setLevel = sym("SLSSpaceSetAbsoluteLevel", as: SpaceSetLevel.self),
              let show = sym("SLSShowSpaces", as: ShowSpaces.self),
              let add = sym("SLSSpaceAddWindowsAndRemoveFromSpaces", as: AddWindows.self) else {
            NSLog("BororeaHalo: SkyLight symbols missing")
            return false
        }
        let cid = main()
        if space == 0 {
            space = create(cid, 1, nil)
            _ = setLevel(cid, space, 400) // the level used for lock screen notifications
            guard space != 0 else { return false }   // couldn't make the lock screen layer
            _ = show(cid, [NSNumber(value: space)] as CFArray)
        }
        // This call's return value isn't a reliable status: it's non-zero even when the window
        // does move to the lock screen. Treating it as an error hid the overlay every time,
        // so it's only logged. Real failures (missing symbols, no layer) are caught above.
        let result = add(cid, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
        if !loggedAddResult { loggedAddResult = true; NSLog("BororeaHalo: lock screen layer \(space), add result \(result)") }
        return true
    }
    private static var loggedAddResult = false
}
