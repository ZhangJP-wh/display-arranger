import Darwin
import Foundation

/// Reads the lock flag the login window keeps in the current session.
/// There is no documented "is the screen locked?" call. `com.apple.screenIsUnlocked`
/// is the signal we wait for; this check is only so a wake from deep sleep is not
/// treated as "the person is already at the desktop" while the lock screen is up.
enum SessionLock {
    private static let copySession: (() -> CFDictionary?)? = {
        // RTLD_DEFAULT is -2. The symbol is present on current macOS but not in the Swift overlay.
        guard let raw = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSessionCopyCurrentDictionary") else {
            return nil
        }
        typealias Function = @convention(c) () -> CFDictionary?
        return unsafeBitCast(raw, to: Function.self)
    }()

    static func isLocked() -> Bool {
        guard let copySession else { return false }
        guard let dictionary = copySession() as NSDictionary? else { return false }
        let value = dictionary["CGSSessionScreenIsLocked"]
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.intValue != 0 }
        return false
    }
}
