import AppKit
import SwiftUI
import MountCore

struct MountsView: View {
    @ObservedObject var controller: Controller
    @State private var editing: MountConfig?
    @State private var confirmReconnect: MountConfig?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MountManager").font(.system(size: 28, weight: .bold))
                    Text("Your remote folders, close at hand.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button { controller.refresh() } label: { Label("Check Now", systemImage: "arrow.clockwise") }
                Button { editing = MountConfig(name: "", host: "", remotePath: "/", localPath: "", keepalive: (controller.displays.map { $0.config.keepalive }.max() ?? 19) + 1) } label: { Label("Add Mount", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            }.padding(24)
            Divider()
            ScrollView {
                LazyVStack(spacing: 14) {
                    if controller.displays.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "externaldrive.badge.plus").font(.system(size: 40)).foregroundStyle(.secondary)
                            Text("Add your first remote folder").font(.title3.bold())
                            Text("Use an existing SSH alias and an empty local folder.").foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity).padding(48)
                    }
                    ForEach(controller.displays) { display in
                        MountCard(display: display,
                                  connect: { controller.operate(display.id, action: "connect") },
                                  disconnect: { controller.operate(display.id, action: "disconnect") },
                                  reconnect: { confirmReconnect = display.config },
                                  edit: { editing = display.config })
                    }
                }.padding(24)
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
                Text("Automatic recovery follows your choice. Disconnect stays off until you connect again.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show Log") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MountManager")) }.buttonStyle(.link)
            }.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(minWidth: 800, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $editing) { config in MountEditor(config: config, controller: controller) }
        .alert("Reconnect this mount?", isPresented: Binding(get: { confirmReconnect != nil }, set: { if !$0 { confirmReconnect = nil } })) {
            Button("Cancel", role: .cancel) { confirmReconnect = nil }
            Button("Reconnect") { if let mount = confirmReconnect { controller.operate(mount.id, action: "reconnect") }; confirmReconnect = nil }
        } message: { Text("Open files may briefly lose access. If the folder is busy, MountManager will leave it mounted and show a message.") }
        .alert("MountManager", isPresented: Binding(get: { controller.error != nil }, set: { if !$0 { controller.error = nil } })) {
            Button("OK") { controller.error = nil }
        } message: { Text(controller.error ?? "") }
    }
}

struct MountCard: View {
    let display: MountDisplay
    let connect: () -> Void
    let disconnect: () -> Void
    let reconnect: () -> Void
    let edit: () -> Void
    var color: Color { !display.config.desiredConnected ? .secondary : display.observation.transport && display.observation.readable != false ? .green : .orange }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 14) {
                Image(systemName: "externaldrive.connected.to.line.below").font(.system(size: 27)).foregroundStyle(color).frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(display.config.name).font(.title3.bold()); if display.config.readOnly { Text("READ ONLY").font(.caption2.bold()).foregroundStyle(.secondary) } }
                    HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); Text(display.title).font(.subheadline).foregroundStyle(color) }
                }
                Spacer()
                Text(display.config.desiredConnected ? "AUTO RECOVERY ON" : "AUTO RECOVERY PAUSED")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(Color.primary.opacity(0.045)).clipShape(Capsule())
                Button(action: edit) { Image(systemName: "pencil") }.help("Edit mount").disabled(display.busy != nil)
            }
            VStack(alignment: .leading, spacing: 6) {
                pathRow("Remote", display.config.source)
                pathRow("Local", display.config.localPath)
            }
            HStack(alignment: .top, spacing: 10) {
                Text(display.message ?? display.observation.detail).font(.caption).foregroundStyle(display.message == nil ? Color.secondary : Color.orange).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                if let checked = display.checked { Text(checked, style: .time).font(.caption).foregroundStyle(.tertiary) }
            }
            HStack {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: display.config.localPath)) } label: { Label("Open Folder", systemImage: "folder") }.disabled(!display.observation.mounted)
                Spacer()
                if let retry = display.nextRetry, display.config.desiredConnected, !display.observation.transport {
                    Text("Next retry \(retry, style: .relative)").font(.caption).foregroundStyle(.secondary)
                }
                if display.observation.mounted {
                    Button("Reconnect…", action: reconnect).disabled(display.busy != nil || !display.observation.matchingSource)
                }
                if display.config.desiredConnected || display.observation.mounted {
                    Button("Disconnect", action: disconnect).disabled(display.busy != nil || !display.observation.matchingSource)
                }
                if !display.config.desiredConnected || !display.observation.mounted {
                    Button("Connect", action: connect).buttonStyle(.borderedProminent).disabled(display.busy != nil || !display.observation.matchingSource)
                }
            }
        }.padding(18)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.07)))
    }
    func pathRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
            Text(value).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
        }.font(.system(size: 12, design: .monospaced))
    }
}

struct MountEditor: View {
    @Environment(\.dismiss) var dismiss
    @State var config: MountConfig
    @ObservedObject var controller: Controller
    @State private var problem: String?
    private struct FolderCheck: Equatable {
        let path: String?
        let revision: Int
    }
    @State private var revision = 0
    @State private var checked: (request: FolderCheck, status: LocalFolder)?
    @State private var saving = false

    var body: some View {
        let existing = controller.displays.first { $0.id == config.id }
        let mounted = existing?.observation.mounted == true
        let draft = config.preparedForSave(existing: existing?.config)
        let issue = draft.localFolderProblem(others: controller.displays.map(\.config))
        let request = FolderCheck(path: mounted || issue != nil ? nil : draft.localPath, revision: revision)
        let status = checked?.request == request ? checked?.status : nil

        VStack(alignment: .leading, spacing: 18) {
            Text(existing == nil ? "Add Mount" : "Edit Mount").font(.title2.bold())
            Form {
                TextField("Name", text: $config.name)
                TextField("SSH alias or user@host", text: $config.host).disabled(mounted)
                TextField("Remote folder", text: $config.remotePath).disabled(mounted)
                LabeledContent("Local mount folder") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("Local mount folder", text: $config.localPath, prompt: Text("~/Mounts/Project"))
                                .labelsHidden()
                            Button("Choose…") {
                                chooseFolder(startingAt: status == .empty || status == .occupied ? draft.localPath : nil)
                            }
                                .accessibilityLabel("Choose local mount folder")
                        }.disabled(mounted)
                        if !mounted {
                            folderFeedback(issue: issue, status: status)
                                .font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Toggle("Read-only access", isOn: $config.readOnly).disabled(mounted)
            }.disabled(saving)
            GroupBox("Folder mapping") {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    mappingRow("From", draft.host.isEmpty || draft.remotePath.isEmpty ? nil : draft.source, prompt: "Enter an SSH host and remote folder")
                    mappingRow("To this Mac", draft.localPath.isEmpty ? nil : draft.localPath, prompt: "Choose or type a local folder")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            if mounted {
                Text("Disconnect before changing the host, folders or access mode.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if existing == nil {
                Text("This mount stays disconnected until you choose Connect. It will use your existing SSH settings.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if mounted { save(draft) }
                    else { saving = true; revision += 1 }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(saving || (!mounted && status?.canSave != true))
            }
        }.padding(24).frame(width: 580)
        .onChange(of: config) { _ in problem = nil }
        .task(id: request) {
            guard let path = request.path else { saving = false; return }
            // Debounce typing. Save starts a fresh check even when the path
            // hasn't changed. Never apply a previous folder's result.
            if !saving {
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            }
            let result = await Task.detached(priority: .utility) { LocalFolder.inspect(path) }.value
            guard !Task.isCancelled else { return }
            checked = (request, result)
            if saving {
                saving = false
                if result.canSave { save(draft) }
            }
        }
    }

    private func save(_ draft: MountConfig) {
        if controller.save(draft) { dismiss() }
        else { problem = controller.error; controller.error = nil }
    }

    private func chooseFolder(startingAt path: String?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose an empty local folder for this mount."
        if let path { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        if panel.runModal() == .OK, let folder = panel.url {
            config.localPath = folder.path
            revision += 1
        }
    }

    @ViewBuilder
    private func folderFeedback(issue: String?, status: LocalFolder?) -> some View {
        if config.localPath.isEmpty {
            Text("Choose an empty folder or type a new path.").foregroundStyle(.secondary)
        } else if let issue {
            Text(issue).foregroundStyle(.red)
        } else if let status {
            HStack {
                switch status {
                case .empty:
                    Label("This folder is empty.", systemImage: "checkmark.circle")
                case .missing:
                    Text("Connect will try to create this folder.").foregroundStyle(.secondary)
                case .occupied:
                    Text("This folder isn’t empty. Choose another folder.").foregroundStyle(.red)
                case .notDirectory:
                    Text("This path points to a file. Choose a folder.").foregroundStyle(.red)
                case .unavailable:
                    Text("Can’t read this folder. Check access or choose another.").foregroundStyle(.red)
                }
                if !status.canSave { Button("Check Again") { revision += 1 }.buttonStyle(.link) }
            }
        } else {
            Text("Checking folder…").foregroundStyle(.secondary)
        }
    }

    private func mappingRow(_ label: String, _ path: String?, prompt: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).fixedSize()
            if let path {
                Text(path).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .lineLimit(2).truncationMode(.middle).help(path)
            } else {
                Text(prompt).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}
