import Foundation
import Darwin

public struct CommandResult {
    public let code: Int32
    public let output: String
    public let timedOut: Bool
}

public enum Command {
    // Nonblocking drainage avoids both short-command callback races and the
    // inherited-pipe EOF wait when sshfs leaves a daemon/transport running.
    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 12) -> CommandResult {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
        let fd = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        func drain() {
            while true {
                let count = Darwin.read(fd, &buffer, buffer.count)
                if count <= 0 { break }
                bytes.append(contentsOf: buffer.prefix(count))
            }
        }
        do { try process.run() } catch { return CommandResult(code: 127, output: error.localizedDescription, timedOut: false) }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { drain(); usleep(10_000) }
        let timeoutReached = process.isRunning
        if timeoutReached {
            process.terminate()
            let grace = Date().addingTimeInterval(1)
            while process.isRunning && Date() < grace { drain(); usleep(10_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
        }
        drain()
        return CommandResult(code: timeoutReached ? 124 : process.terminationStatus, output: String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), timedOut: timeoutReached)
    }
}

public struct ProcessRow {
    public let pid: Int
    public let parent: Int
    public let command: String
    public init(pid: Int, parent: Int, command: String) { self.pid = pid; self.parent = parent; self.command = command }
}
public enum ProcessTree {
    public static func parse(_ text: String) -> [ProcessRow] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard fields.count == 3, let pid = Int(fields[0]), let parent = Int(fields[1]) else { return nil }
            return ProcessRow(pid: pid, parent: parent, command: String(fields[2]))
        }
    }
    public static func descendants(_ root: Int, rows: [ProcessRow]) -> Set<Int> {
        var result: Set<Int> = [root]
        for _ in 0..<32 {
            let additions = Set(rows.filter { result.contains($0.parent) }.map(\.pid))
            let expanded = result.union(additions)
            if expanded == result { break }; result = expanded
        }
        return result
    }
}
