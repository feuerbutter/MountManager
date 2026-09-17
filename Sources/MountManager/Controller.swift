import AppKit
import Foundation
import MountCore

struct MountDisplay: Identifiable {
    var config: MountConfig
    var observation = MountObservation()
    var busy: String? = nil
    var message: String? = nil
    var checked: Date? = nil
    var nextRetry: Date? = nil
    var id: String { config.id }
    var title: String {
        if let busy { return busy }
        if !observation.matchingSource { return "Needs attention" }
        if !config.desiredConnected { return observation.mounted ? "Paused · still mounted" : "Disconnected" }
        if observation.mounted && observation.transport { return observation.readable == false ? "Connected · check access" : "Connected" }
        return observation.mounted ? "Reconnecting" : "Waiting to connect"
    }
}

final class Controller: ObservableObject {
    @Published var displays: [MountDisplay] = []
    @Published var error: String? = nil
    private let store = ConfigStore()
    private let service = MountService()
    private let worker = DispatchQueue(label: "io.github.mountmanager.worker")
    private var timer: Timer?
    private var running = false
    private var attempts: [String: Int] = [:]
    private var missingSince: [String: Date] = [:]
    var onChange: (() -> Void)?

    init() {
        do { displays = try store.load().map { MountDisplay(config: $0) } }
        catch { self.error = "Could not load mount settings: \(error.localizedDescription). Automatic recovery is stopped." }
    }
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        refresh()
    }
    func log(_ text: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MountManager/controller.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("\(ISO8601DateFormatter().string(from: Date())) \(text)\n".utf8)
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url) }
        else if let handle = try? FileHandle(forWritingTo: url) { _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data); try? handle.close() }
    }
    private func persist(_ values: [MountDisplay]) -> Bool {
        do { try store.save(values.map(\.config)); return true }
        catch { self.error = "Settings could not be saved: \(error.localizedDescription). No mount operation was started."; return false }
    }
    func save(_ config: MountConfig) -> Bool {
        do { try config.validate(others: displays.map(\.config)) }
        catch { self.error = error.localizedDescription; return false }
        var values = displays
        if let index = values.firstIndex(where: { $0.id == config.id }) {
            if values[index].observation.mounted && (values[index].config.host != config.host || values[index].config.remotePath != config.remotePath || values[index].config.localPath != config.localPath || values[index].config.readOnly != config.readOnly) {
                error = "Disconnect this mount before changing its folders, SSH host or access mode."; return false
            }
            values[index].config = config
        } else { values.append(MountDisplay(config: config)) }
        guard persist(values) else { return false }
        displays = values; onChange?(); refresh(); return true
    }
    func refresh() {
        guard !running else { return }
        running = true
        let configs = displays.map(\.config)
        worker.async {
            let observations = configs.map { ($0.id, self.service.observe($0)) }
            DispatchQueue.main.async {
                self.running = false
                for (id, observation) in observations {
                    guard let index = self.displays.firstIndex(where: { $0.id == id }) else { continue }
                    let previous = self.displays[index].observation
                    if self.displays[index].checked == nil || previous.mounted != observation.mounted || previous.transport != observation.transport || previous.processAlive != observation.processAlive || previous.readable != observation.readable {
                        self.log("\(self.displays[index].config.name): observed mounted=\(observation.mounted) daemon=\(observation.processAlive) transport=\(observation.transport) readable=\(String(describing: observation.readable)) orphaned=\(observation.orphaned) \(observation.detail)")
                    }
                    self.displays[index].observation = observation
                    self.displays[index].checked = Date()
                    if observation.transport {
                        self.displays[index].message = nil
                        self.missingSince[id] = nil; self.attempts[id] = 0; self.displays[index].nextRetry = nil
                    } else if self.missingSince[id] == nil { self.missingSince[id] = Date() }
                }
                self.onChange?()
                self.recoverNext()
            }
        }
    }
    private func recoverNext() {
        for display in displays where display.busy == nil {
            let action = RecoveryPolicy.action(desired: display.config.desiredConnected, observation: display.observation, retryReady: Date() >= (display.nextRetry ?? .distantPast), disconnectedFor: Date().timeIntervalSince(missingSince[display.id] ?? Date()))
            if action != .none { operate(display.id, action: action == .connect ? "connect" : "recover", automatic: true); return }
        }
    }
    func operate(_ id: String, action: String, automatic: Bool = false) {
        guard let index = displays.firstIndex(where: { $0.id == id }), displays[index].busy == nil else { return }
        // The serial worker orders a disconnect behind an already-running
        // observation. Persist intent now so its result cannot re-arm recovery.
        var values = displays
        values[index].config.desiredConnected = action != "disconnect"
        guard persist(values) else { return }
        displays = values
        let config = displays[index].config
        displays[index].busy = action == "disconnect" ? "Disconnecting…" : action == "connect" ? "Connecting…" : "Reconnecting…"
        displays[index].message = nil
        onChange?()
        worker.async {
            var failure: String? = nil
            do {
                if action != "connect" { try self.service.disconnect(config) }
                if action != "disconnect" { try self.service.connect(config) }
            } catch { failure = error.localizedDescription }
            let observation = self.service.observe(config)
            DispatchQueue.main.async {
                guard let current = self.displays.firstIndex(where: { $0.id == id }) else { return }
                self.displays[current].busy = nil
                self.displays[current].observation = observation
                self.displays[current].checked = Date()
                self.displays[current].message = failure
                let attempt = self.attempts[id, default: 0]
                self.displays[current].nextRetry = observation.transport ? nil : Date().addingTimeInterval(RecoveryPolicy.delay(attempt))
                self.attempts[id] = observation.transport ? 0 : attempt + 1
                self.log("\(config.name): \(automatic ? "automatic " : "manual ")\(action); mounted=\(observation.mounted) transport=\(observation.transport) \(failure ?? "ok")")
                self.onChange?()
            }
        }
    }
}
