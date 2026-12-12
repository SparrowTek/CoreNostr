import Foundation
#if canImport(os)
import os
#endif

public enum NostrLogLevel: Int, Sendable {
    case debug = 0
    case info = 1
    case warn = 2
    case error = 3
    case none = 4
}

/// Who may read what the logger writes.
public enum NostrLogPrivacy: Sendable {
    /// Messages are private data to the system log: readable while a debugger is
    /// attached, `<private>` to anything that collects logs from a device.
    case `private`
    
    /// Messages are stored in the clear, readable by whoever has the device's logs.
    case `public`
}

/// The logger intentionally isn't isolated to any actor — logging happens
/// everywhere, including off-main network code, and hopping to MainActor for
/// every log call is a non-trivial latency cost. The configuration vars are
/// `nonisolated(unsafe)` under the convention that callers configure them
/// once at app startup (on main) and then only read from them; the underlying
/// `os.Logger` is thread-safe for concurrent reads.
///
/// What looks like key material is blanked out of every message before it is
/// written (``Security/redactSecrets(in:)``). What remains — relay addresses, what
/// a relay answered, the text of a note — is still somebody's data, so messages
/// are private to the system log unless ``privacy`` says otherwise.
public enum NostrLogger {
    nonisolated(unsafe) public static var level: NostrLogLevel = .warn
    nonisolated(unsafe) public static var isEnabled: Bool = true
    nonisolated(unsafe) public static var subsystem: String = "dev.sparrowtek.corenostr"
    nonisolated(unsafe) public static var category: String = "CoreNostr"
    nonisolated(unsafe) public static var privacy: NostrLogPrivacy = .private

    public static func setLevel(_ newLevel: NostrLogLevel) { level = newLevel }

    public static func debug(_ message: @autoclosure () -> String) { log(.debug, message()) }
    public static func info(_ message: @autoclosure () -> String)  { log(.info,  message()) }
    public static func warn(_ message: @autoclosure () -> String)  { log(.warn,  message()) }
    public static func error(_ message: @autoclosure () -> String) { log(.error, message()) }

    private static func log(_ level: NostrLogLevel, _ message: String) {
        guard isEnabled, level.rawValue >= Self.level.rawValue, Self.level != .none else { return }
        let redacted = Security.redactSecrets(in: message)
        #if canImport(os)
        let logger = Logger(subsystem: subsystem, category: category)
        // The privacy of an interpolation is fixed when the code is compiled, so
        // each choice needs a call of its own.
        switch (level, privacy) {
        case (.debug, .private): logger.debug("\(redacted, privacy: .private)")
        case (.debug, .public): logger.debug("\(redacted, privacy: .public)")
        case (.info, .private): logger.info("\(redacted, privacy: .private)")
        case (.info, .public): logger.info("\(redacted, privacy: .public)")
        case (.warn, .private): logger.warning("\(redacted, privacy: .private)")
        case (.warn, .public): logger.warning("\(redacted, privacy: .public)")
        case (.error, .private): logger.error("\(redacted, privacy: .private)")
        case (.error, .public): logger.error("\(redacted, privacy: .public)")
        case (.none, _): break
        }
        #else
        let prefix: String
        switch level {
        case .debug: prefix = "[DEBUG]"
        case .info:  prefix = "[INFO]"
        case .warn:  prefix = "[WARN]"
        case .error: prefix = "[ERROR]"
        case .none:  return
        }
        print("CoreNostr \(prefix) \(redacted)")
        #endif
    }
}
