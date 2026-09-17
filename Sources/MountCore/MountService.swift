import Foundation
import Darwin

// Allow existing SSH ProxyCommand/ProxyJump routes time to connect.
public enum MountConnection {
    public static let connectTimeout = 90
    public static let commandTimeout: TimeInterval = 110
    public static func awaitRegistration(timeout: TimeInterval = 5, observe: () -> MountObservation) -> MountObservation {
        let deadline = Date().addingTimeInterval(timeout)
        var result = observe()
        while !result.mounted && result.matchingSource && Date() < deadline {
            usleep(200_000)
            result = observe()
        }
        return result
    }
    public static func options(_ config: MountConfig) -> [String] {
        ["-o", "ConnectTimeout=\(connectTimeout)", "-o", "ControlMaster=no", "-o", "ControlPath=none"]
    }
}

public final class MountService {
    public init() {}
    public func observe(_ config: MountConfig, checkRead: Bool = true) -> MountObservation {
        let mountResult = Command.run("/sbin/mount", [])
        guard mountResult.code == 0, !mountResult.output.isEmpty else { return MountObservation(matchingSource: false, detail: "Could not read the mount table. Recovery is deferred.") }
        let table = mountResult.output
        guard let line = table.components(separatedBy: .newlines).first(where: { $0.contains(" on \(config.localPath) (") }) else { return MountObservation(detail: "Not mounted") }
        guard line.hasPrefix(config.source + " on ") else {
            return MountObservation(mounted: true, matchingSource: false, detail: "Another filesystem uses this mount folder. It will not be changed.")
        }
        let processResult = Command.run("/bin/ps", ["-axo", "pid=,ppid=,command="])
        let rows = ProcessTree.parse(processResult.output)
        guard processResult.code == 0, !rows.isEmpty else { return MountObservation(mounted: true, matchingSource: false, detail: "Could not inspect transport processes. Recovery is deferred.") }
        let alive = rows.contains { row in
            let executable = row.command.split(separator: " ").first.map(String.init) ?? ""
            return URL(fileURLWithPath: executable).lastPathComponent == "sshfs" && row.command.contains(config.source) && row.command.contains(config.localPath)
        }
        let roots = rows.filter { row in
            let words = row.command.split(separator: " ").map(String.init)
            return words.first.map { URL(fileURLWithPath: $0).lastPathComponent == "ssh" } == true && words.contains("-oServerAliveInterval=\(config.keepalive)") && words.contains(config.host) && row.command.contains("-s sftp")
        }
        var pids = Set<Int>()
        for root in roots { pids.formUnion(ProcessTree.descendants(root.pid, rows: rows)) }
        let transport = !pids.isEmpty && Command.run("/usr/sbin/lsof", ["-nP", "-a", "-p", pids.sorted().map(String.init).joined(separator: ","), "-iTCP", "-sTCP:ESTABLISHED"], timeout: 4).code == 0
        var readable: Bool? = nil
        var orphaned = false
        var detail = transport ? "SFTP connection established" : "Waiting for the SFTP connection"
        if checkRead {
            let probe = Command.run("/usr/bin/perl", ["-e", "alarm 4; opendir(my $d, $ARGV[0]) or die qq($!\\n); my $n=0; while (defined(my $e=readdir($d))) { next if $e eq q(.) || $e eq q(..); ++$n; last if $n>=64; } print qq(Directory readable ($n entries sampled)\\n);", config.localPath], timeout: 5)
            readable = probe.code == 0
            orphaned = !alive && roots.isEmpty && [ENXIO, ENOTCONN].contains(probe.code)
            if probe.code == 0 { detail = probe.output.isEmpty ? "Folder read succeeded" : probe.output }
            else if [ENXIO, ENOTCONN].contains(probe.code) { detail = "Filesystem is unavailable (disconnected device). A surviving SSH socket does not establish folder access. Close files using this mount and try Reconnect." }
            else if transport { detail = "SFTP connected; folder read unavailable. Access may be restricted or the filesystem may be slow." }
            else { detail = probe.timedOut ? "Folder read timed out; waiting for reconnection" : "Folder unavailable; waiting for reconnection" }
        }
        return MountObservation(mounted: true, processAlive: alive, transport: transport, readable: readable, orphaned: orphaned, detail: detail)
    }

    public func connect(_ config: MountConfig) throws {
        let observation = observe(config, checkRead: false)
        if observation.mounted {
            if !observation.matchingSource { throw MountError.message(observation.detail) }
            return
        }
        let fm = FileManager.default
        try fm.createDirectory(atPath: config.localPath, withIntermediateDirectories: true)
        if !(try fm.contentsOfDirectory(atPath: config.localPath)).isEmpty { throw MountError.message("The local folder is not empty. Choose an empty mount folder so existing files remain visible.") }
        guard let sshfs = ["/usr/local/bin/sshfs", "/opt/homebrew/bin/sshfs"].first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw MountError.message("sshfs is not installed. Install macFUSE and sshfs before connecting.")
        }
        var args = [config.source, config.localPath, "-o", "reconnect", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=\(config.keepalive)", "-o", "ServerAliveCountMax=3", "-o", "volname=\(config.name)", "-o", "defer_permissions", "-o", "noappledouble", "-o", "noapplexattr"]
        args += MountConnection.options(config)
        if config.readOnly { args += ["-o", "ro"] }
        let result = Command.run(sshfs, args, timeout: MountConnection.commandTimeout)
        logConnection(config, "sshfs exit=\(result.code): " + result.output)
        if result.code != 0 { throw MountError.message(result.timedOut ? "Connection attempt timed out. Recovery will retry." : result.output) }
        // macFUSE can publish the registration just after sshfs daemonizes.
        let established = MountConnection.awaitRegistration { observe(config, checkRead: false) }
        guard established.mounted, established.matchingSource else {
            throw MountError.message("sshfs exited without establishing the mount. Recovery will retry; details are in Show Log.")
        }
    }

    private func logConnection(_ config: MountConfig, _ message: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MountManager/connection.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("\(ISO8601DateFormatter().string(from: Date())) \(config.name): \(message)\n".utf8)
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url) }
        else if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data); try? handle.close()
        }
    }

    public func disconnect(_ config: MountConfig) throws {
        let observation = observe(config, checkRead: false)
        guard observation.mounted else { return }
        guard observation.matchingSource else { throw MountError.message(observation.detail) }
        // Normal unmounts remain the default for every live/busy filesystem.
        let result = Command.run("/usr/sbin/diskutil", ["unmount", config.localPath], timeout: 15)
        if result.code == 0 { return }
        let direct = Command.run("/sbin/umount", [config.localPath], timeout: 8)
        if direct.code == 0 { return }
        let current = observe(config)
        if current.orphaned {
            let handles = Command.run("/usr/sbin/lsof", ["-nP", "-Fpcfatn", "+f", "--", config.localPath], timeout: 8)
            if StaleMountPolicy.canRelease(current, handleExit: handles.code, handleOutput: handles.output), observe(config).orphaned {
                let release = Command.run("/sbin/umount", ["-f", config.localPath], timeout: 8)
                if release.code == 0 { return }
                throw MountError.message("The dead filesystem could not be released. " + release.output)
            }
        }
        throw MountError.message("Could not unmount safely. Close files or terminals using this folder, then retry. " + direct.output)
    }
}
