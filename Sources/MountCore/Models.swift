import Foundation

public struct MountConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var host: String
    public var remotePath: String
    public var localPath: String
    public var keepalive: Int
    public var desiredConnected: Bool
    public var readOnly: Bool
    public init(id: String = UUID().uuidString, name: String, host: String, remotePath: String, localPath: String, keepalive: Int, desiredConnected: Bool = false, readOnly: Bool = false) {
        self.id = id; self.name = name; self.host = host; self.remotePath = remotePath
        self.localPath = localPath; self.keepalive = keepalive
        self.desiredConnected = desiredConnected; self.readOnly = readOnly
    }
    public var source: String { "\(host):\(remotePath)" }

    // Preview and save use the same spelling. Don't turn an empty or relative
    // entry into a path under the process's current directory.
    public func preparedForSave(existing: MountConfig? = nil) -> MountConfig {
        var value = self
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if localPath != existing?.localPath {
            let path = (localPath as NSString).expandingTildeInPath
            // Lexical normalization keeps the chosen spelling even if a
            // directory appears between preview and Save (e.g. /private/tmp).
            if path.hasPrefix("/") {
                value.localPath = URL(fileURLWithPath: path, isDirectory: true).standardized.path
            }
        }
        return value
    }

    private static func standardPath(_ path: String) -> String {
        URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    }

    public func localFolderProblem(others: [MountConfig]) -> String? {
        guard localPath.hasPrefix("/"), !localPath.contains(where: \.isNewline) else {
            return "Choose a folder or start the path with / or ~/."
        }
        let normalized = Self.standardPath(localPath)
        if normalized == "/" { return "Choose a folder below the filesystem root." }
        for other in others where other.id != id {
            let existing = Self.standardPath(other.localPath)
            if normalized == existing || normalized.hasPrefix(existing + "/") || existing.hasPrefix(normalized + "/") {
                return "Mount folders must be separate, not equal or nested."
            }
        }
        return nil
    }

    public func validate(others: [MountConfig]) throws {
        func invalid(_ text: String) throws { throw MountError.message(text) }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try invalid("Enter a mount name.") }
        if host.isEmpty || host.hasPrefix("-") || host.contains(where: { $0.isWhitespace }) { try invalid("Enter an SSH alias or user@host, without spaces.") }
        if !remotePath.hasPrefix("/") || remotePath.contains("\n") { try invalid("Remote folder must be an absolute path.") }
        if let problem = localFolderProblem(others: others) { try invalid(problem) }
        for other in others where other.id != id {
            if keepalive == other.keepalive { try invalid("Mount transport identifiers must be unique.") }
        }
    }
}

public enum MountError: LocalizedError {
    case message(String)
    public var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
}

public struct MountObservation {
    public var mounted: Bool
    public var matchingSource: Bool
    public var processAlive: Bool
    public var transport: Bool
    public var orphaned: Bool
    public var readable: Bool?
    public var detail: String
    public init(mounted: Bool = false, matchingSource: Bool = true, processAlive: Bool = false, transport: Bool = false, readable: Bool? = nil, orphaned: Bool = false, detail: String = "") {
        self.mounted = mounted; self.matchingSource = matchingSource; self.processAlive = processAlive
        self.transport = transport; self.readable = readable; self.orphaned = orphaned; self.detail = detail
    }
}

public enum RecoveryAction: Equatable { case none, connect, recover }
public enum RecoveryPolicy {
    public static let delays: [TimeInterval] = [5, 15, 30, 60, 120, 300]
    public static func delay(_ attempt: Int) -> TimeInterval { delays[min(max(attempt, 0), delays.count - 1)] }
    public static func action(desired: Bool, observation: MountObservation, retryReady: Bool, disconnectedFor: TimeInterval) -> RecoveryAction {
        guard desired, retryReady, observation.matchingSource else { return .none }
        if !observation.mounted { return .connect }
        // Give sshfs reconnect time to restore its transport. Never tear down an
        // established mount because a new login or a privacy-filtered read fails.
        if observation.transport { return .none }
        return disconnectedFor >= 90 ? .recover : .none
    }
}

public final class ConfigStore {
    public let url: URL
    public init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MountManager/mounts.json")) { self.url = url }
    public func load() throws -> [MountConfig] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([MountConfig].self, from: Data(contentsOf: url))
    }
    public func save(_ mounts: [MountConfig]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(mounts).write(to: url, options: .atomic)
    }
}

// A dead FUSE registration with no daemon cannot reconnect while an editor
// retains its old cwd. Only release this proven orphan when lsof is complete
// and reports no writable or unknown file handles.
public enum StaleMountPolicy {
    public static func canRelease(_ observation: MountObservation, handleExit: Int32, handleOutput: String) -> Bool {
        guard observation.mounted, observation.matchingSource, observation.orphaned,
              !observation.processAlive, !observation.transport else { return false }
        if handleExit == 1 && handleOutput.isEmpty { return true }
        guard handleExit == 0, !handleOutput.isEmpty else { return false }
        var descriptor: String? = nil
        var access: String? = nil
        func safeHandle() -> Bool {
            guard let descriptor else { return true }
            return ["cwd", "rtd", "txt"].contains(descriptor) || access == "r"
        }
        for line in handleOutput.components(separatedBy: .newlines) where !line.isEmpty {
            let value = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            switch line.first {
            case "f":
                if !safeHandle() { return false }
                descriptor = value; access = nil
            case "a": access = value
            case "p", "c", "t", "n": break
            default: return false // includes lsof diagnostics or partial-query warnings
            }
        }
        return descriptor != nil && safeHandle()
    }
}
