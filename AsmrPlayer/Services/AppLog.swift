import Foundation
import UIKit

/// Lightweight in-app log for diagnosing launch/playback issues on
/// device (Settings → 诊断 → 查看日志). Lines are appended synchronously
/// so the last entries survive a crash; the file is trimmed at launch.
enum AppLog {
    private static let lock = NSLock()
    private static var started = false
    private static let maxBytes = 512 * 1024

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("app.log")
    }

    /// Call as early as possible (App init). Records environment and
    /// installs an uncaught-exception handler that logs before dying.
    static func start() {
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        guard first else { return }
        trimIfNeeded()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        log("=== launch ===")
        log("app \(version) (\(build)) iOS \(UIDevice.current.systemVersion) device \(UIDevice.current.model) \(machineIdentifier())")
        NSSetUncaughtExceptionHandler { exception in
            AppLog.log("UNCAUGHT EXCEPTION \(exception.name.rawValue): \(exception.reason ?? "")")
            AppLog.log(exception.callStackSymbols.joined(separator: "\n"))
        }
    }

    static func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.synchronizeFile()
            handle.closeFile()
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func read() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "（暂无日志）"
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static func trimIfNeeded() {
        let url = fileURL
        guard let data = try? Data(contentsOf: url), data.count > maxBytes else { return }
        // Keep the newest half, starting at a line boundary.
        var tail = data.suffix(maxBytes / 2)
        if let newline = tail.firstIndex(of: 0x0A) {
            tail = tail.suffix(from: tail.index(after: newline))
        }
        try? Data(tail).write(to: url, options: .atomic)
    }

    private static func machineIdentifier() -> String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        let chars = mirror.children.compactMap { $0.value as? Int8 }
        let bytes = chars.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(bytes: bytes, encoding: .utf8) ?? "?"
    }
}
