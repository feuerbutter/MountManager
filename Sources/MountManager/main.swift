import AppKit
import SwiftUI
import MountCore
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private var window: NSWindow!
    private var controller: Controller!
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        controller = Controller()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 670), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "MountManager"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MountsView(controller: controller))
        window.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "externaldrive.connected.to.line.below", accessibilityDescription: "MountManager")
        item.button?.image?.isTemplate = true
        controller.onChange = { [weak self] in self?.updateMenu() }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("io.github.mountmanager.show"), object: nil, queue: .main) { [weak self] _ in self?.showWindow() }
        updateMenu(); controller.start()
        if !CommandLine.arguments.contains("--agent") { showWindow() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    @objc func showWindow() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    @objc func checkNow() { controller.refresh() }
    @objc func quit() { NSApp.terminate(nil) }
    func updateMenu() {
        let menu = NSMenu()
        let connected = controller.displays.filter { $0.observation.transport }.count
        item.button?.toolTip = "MountManager: \(connected)/\(controller.displays.count) connected"
        for display in controller.displays {
            let row = NSMenuItem(title: "\(display.config.name): \(display.title)", action: #selector(showWindow), keyEquivalent: "")
            row.target = self; menu.addItem(row)
        }
        menu.addItem(.separator())
        for (title, action) in [("Open MountManager…", #selector(showWindow)), ("Check Now", #selector(checkNow)), ("Quit (pause recovery until reopened)", #selector(quit))] {
            let row = NSMenuItem(title: title, action: action, keyEquivalent: ""); row.target = self; menu.addItem(row)
        }
        item.menu = menu
    }
}

if CommandLine.arguments.contains("--status") {
    do {
        let service = MountService()
        for config in try ConfigStore().load() {
            let observation = service.observe(config)
            print("\(config.name): desired=\(config.desiredConnected) mounted=\(observation.mounted) transport=\(observation.transport) readable=\(String(describing: observation.readable)) \(observation.detail)")
        }
    } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
} else {
    let lockURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MountManager/instance.lock")
    try FileManager.default.createDirectory(at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let lockFD = Darwin.open(lockURL.path, O_CREAT | O_RDWR, 0o600)
    guard lockFD >= 0 else { fputs("Could not open the controller lock. No recovery started.\n", stderr); exit(1) }
    guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
        DistributedNotificationCenter.default().postNotificationName(NSNotification.Name("io.github.mountmanager.show"), object: nil, userInfo: nil, deliverImmediately: true)
        exit(0)
    }
    // Hold the descriptor for this controller's lifetime. Crashes release the
    // lock automatically; opening via launchd/Finder cannot create a competitor.
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
