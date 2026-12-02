import AppKit
import Darwin

enum AppIdentity {
    static let productionID = "local.stacktern.mac"
    static let current = Bundle.main.bundleIdentifier ?? "local.stacktern.development"

    static func keychain(_ component: String, bundleID: String = current) -> String {
        "\(bundleID).\(component)"
    }

    static var reopen: Notification.Name { Notification.Name(current + ".reopen-workspace") }
}

// Two copies of the same app can be launched directly from separate build or download directories.
final class AppInstance {
    private let descriptor: Int32
    private init(descriptor: Int32) { self.descriptor = descriptor }
    deinit { close(descriptor) }

    static func acquire(directory: URL) throws -> AppInstance? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(component: "instance.lock")
        let fd = open(file.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return AppInstance(descriptor: fd)
    }

    @MainActor static func earlierCopy() -> NSRunningApplication? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let own = NSRunningApplication.current
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first { app in
            guard !app.isTerminated, app.processIdentifier != own.processIdentifier else { return false }
            if let start = app.launchDate, let current = own.launchDate, start != current { return start < current }
            return app.processIdentifier < own.processIdentifier
        }
    }
}
