import Foundation
import MountCore
var count = 0
func check(_ value: @autoclosure () -> Bool, _ name: String) { count += 1; if !value() { fatalError("FAIL: \(name)") }; print("PASS: \(name)") }
let connected = MountObservation(mounted: true, processAlive: true, transport: true, readable: true)
let offline = MountObservation()
let reconnecting = MountObservation(mounted: true, processAlive: true, transport: false)
check(RecoveryPolicy.action(desired: false, observation: offline, retryReady: true, disconnectedFor: 999) == .none, "intentional off survives absent mount")
check(RecoveryPolicy.action(desired: false, observation: connected, retryReady: true, disconnectedFor: 999) == .none, "busy disconnect stays paused")
check(RecoveryPolicy.action(desired: true, observation: connected, retryReady: true, disconnectedFor: 999) == .none, "healthy mount is retained")
check(RecoveryPolicy.action(desired: true, observation: offline, retryReady: true, disconnectedFor: 999) == .connect, "armed absent mount reconnects")
check(RecoveryPolicy.action(desired: true, observation: offline, retryReady: false, disconnectedFor: 999) == .none, "backoff respected")
check(RecoveryPolicy.action(desired: true, observation: reconnecting, retryReady: true, disconnectedFor: 89) == .none, "sshfs reconnect grace")
check(RecoveryPolicy.action(desired: true, observation: reconnecting, retryReady: true, disconnectedFor: 91) == .recover, "safe recovery after grace")
check(RecoveryPolicy.action(desired: true, observation: MountObservation(mounted: true, matchingSource: false), retryReady: true, disconnectedFor: 999) == .none, "foreign mount preserved")
check(RecoveryPolicy.action(desired: true, observation: MountObservation(mounted: true, transport: true, readable: false), retryReady: true, disconnectedFor: 999) == .none, "privacy failure does not tear down transport")
check(RecoveryPolicy.delay(9) == 300 && RecoveryPolicy.delay(0) == 5, "bounded retry")
let rows = ProcessTree.parse("100 1 ssh\n101 100 nc\n102 101 child\n200 1 unrelated\n201 200 nc")
check(ProcessTree.descendants(100, rows: rows) == [100, 101, 102], "proxy tree excludes unrelated transports")
let paused = MountConfig(name: "Test", host: "my-server", remotePath: "/test", localPath: "/tmp/test", keepalive: 23)
let bytes = try JSONEncoder().encode([paused])
let restored = try JSONDecoder().decode([MountConfig].self, from: bytes)
check(restored.first?.desiredConnected == false, "pause persists across restart")
let result = Command.run("/bin/echo", ["command output"])
check(result.code == 0 && result.output == "command output", "bounded command captures output")
let timeout = Command.run("/bin/sleep", ["3"], timeout: 0.1)
check(timeout.timedOut && timeout.code == 124, "command timeout")
for number in 0..<30 {
    let quick = Command.run("/bin/echo", ["capture-\(number)"])
    check(quick.code == 0 && quick.output == "capture-\(number)", "short-command capture regression \(number)")
}
let inventorySized = Command.run("/usr/bin/perl", ["-e", "print q(x) x 300000"])
check(inventorySized.code == 0 && inventorySized.output.count == 300000, "full process-sized output retained")
let orphan = MountObservation(mounted: true, readable: false, orphaned: true)
let cwdHandle = "p90988\ncCode Helper\nfcwd\na \ntDIR\nn/mount"
check(StaleMountPolicy.canRelease(orphan, handleExit: 0, handleOutput: cwdHandle), "dead FUSE with editor cwd can recover")
check(!StaleMountPolicy.canRelease(connected, handleExit: 0, handleOutput: cwdHandle), "live mount never force released")
check(!StaleMountPolicy.canRelease(orphan, handleExit: 0, handleOutput: "p1\nf7\naw\ntREG\nn/mount/file"), "writer prevents stale release")
check(!StaleMountPolicy.canRelease(orphan, handleExit: 0, handleOutput: "p1\nf7\nau\ntREG\nn/mount/file"), "read-write handle prevents stale release")
check(!StaleMountPolicy.canRelease(orphan, handleExit: 0, handleOutput: "p1\nf7\ntREG\nn/mount/file"), "unknown access prevents stale release")
check(!StaleMountPolicy.canRelease(orphan, handleExit: 1, handleOutput: "lsof: cannot stat"), "incomplete handle query prevents stale release")
check(StaleMountPolicy.canRelease(orphan, handleExit: 1, handleOutput: ""), "dead FUSE without holders can recover")

let mountOptions = MountConnection.options(paused)
check(!mountOptions.contains(where: { $0.contains("ProxyCommand") || $0.contains("ProxyJump") }), "existing SSH route settings are preserved")
check(MountConnection.connectTimeout >= 80 && MountConnection.commandTimeout > Double(MountConnection.connectTimeout), "SSH deadline covers cold route scan with outer grace")
let otherHost = MountConfig(name: "Other", host: "other", remotePath: "/test", localPath: "/tmp/other", keepalive: 24)
check(!MountConnection.options(otherHost).contains(where: { $0.contains("ProxyCommand") }), "other SSH aliases retain their proxy configuration")

var registrationReads = 0
let delayedMount = MountConnection.awaitRegistration(timeout: 1) {
    registrationReads += 1
    return registrationReads < 3 ? offline : connected
}
check(delayedMount.mounted && registrationReads == 3, "delayed macFUSE registration is accepted after daemonization")
check(!MountConnection.awaitRegistration(timeout: 0, observe: { offline }).mounted, "missing registration remains a failed mount")
let configURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("mounts.json")
let store = ConfigStore(url: configURL)
let initial = try store.load()
check(initial.isEmpty, "first launch has no personal mounts")
try store.save([paused])
let saved = try store.load()
check(saved == [paused], "mount settings persist locally")

let sandbox = configURL.deletingLastPathComponent()
let folder = sandbox.appendingPathComponent("Team files", isDirectory: true)
let draft = MountConfig(name: " Project ", host: " lab ", remotePath: "/srv/Team files",
                        localPath: folder.path + "/./", keepalive: 25, readOnly: true)
let preview = draft.preparedForSave()
check(preview.source == "lab:/srv/Team files" && preview.localPath == folder.path, "preview preserves spaces in both paths")
check(preview.name == "Project" && preview.readOnly && !preview.desiredConnected, "new mapping preserves options and starts paused")
check(LocalFolder.inspect(preview.localPath) == .missing && LocalFolder.missing.canSave, "a new folder can be created on Connect")
try preview.validate(others: saved)
try store.save(saved + [preview])
let reopened = try store.load()
check(reopened == [paused, preview] && !FileManager.default.fileExists(atPath: folder.path), "saving preserves existing settings without creating a mount folder")
check(RecoveryPolicy.action(desired: reopened[1].desiredConnected, observation: offline, retryReady: true, disconnectedFor: 999) == .none, "saving a new mapping cannot start recovery")

try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
check(draft.preparedForSave() == preview, "the mapping stays the same when the local folder appears")
check(LocalFolder.inspect(folder.path) == .empty && LocalFolder.empty.canSave, "empty local folder is ready")
let hidden = folder.appendingPathComponent(".hidden")
try Data("sample".utf8).write(to: hidden)
check(LocalFolder.inspect(folder.path) == .occupied && !LocalFolder.occupied.canSave, "rechecking an occupied folder includes hidden files")
check(LocalFolder.inspect(hidden.path) == .notDirectory && !LocalFolder.notDirectory.canSave, "a file cannot be a mount folder")

var revised = preview
revised.desiredConnected = true
revised.name = "Renamed"
check(revised.preparedForSave(existing: preview) == revised && revised.localFolderProblem(others: reopened) == nil, "editing a mount preserves its own folder and recovery choice")
for invalidPath in ["", "relative", "/", "/example/..", paused.localPath, paused.localPath + "/nested", "/tmp"] {
    revised.localPath = invalidPath
    check(revised.preparedForSave().localFolderProblem(others: saved) != nil, "invalid or overlapping folder rejected: \(invalidPath)")
}
revised.localPath = "~/Mounts/Team files"
check(revised.preparedForSave().localPath == FileManager.default.homeDirectoryForCurrentUser.path + "/Mounts/Team files", "typed home path expands for the preview")
print("CHECKS \(count) FAILURES 0")
