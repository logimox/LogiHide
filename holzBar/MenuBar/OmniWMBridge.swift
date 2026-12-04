import AppKit
import Darwin
import DuoStatusKit

/// Local, opt-in presentation for OmniShell. LogiHide retains item ownership and
/// concealment; the separately approved provider only draws exported images.
@MainActor
final class OmniWMBridge {
    private static let commandName = Notification.Name("com.logimox.LogiHide.externalBar.command")
    private static let changedName = Notification.Name("com.logimox.LogiHide.externalBar.changed")
    private weak var appState: AppState?
    private weak var controlItem: ControlItem?
    private let status: DuoStatusIntegration
    private let directory: URL
    private var session = ExternalBarSession(token: UUID().uuidString)
    private var exits: [Int32: DispatchSourceProcess] = [:]
    private var observer: NSObjectProtocol?
    private var observations: [ObservationLoop] = []
    private var items: [String: MenuBarItem] = [:]
    private var ringSize = CGSize(width: 30, height: 22)
    private var exportsRing = false
    private var isInvalidated = false

    init(appState: AppState, controlItem: ControlItem, status: DuoStatusIntegration) {
        self.appState = appState
        self.controlItem = controlItem
        self.status = status
        directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LogiHide/OmniWMBridge", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.commandName, object: nil, queue: .main
        ) { [weak self] notification in
            guard let command = notification.userInfo?["command"] as? String,
                  command.utf8.count <= 8192 else { return }
            Task { @MainActor in self?.receive(command) }
        }
        observations = [
            ObservationLoop.observe { appState.itemManager.itemCache } onChange: { [weak self] _ in self?.publish() },
            ObservationLoop.observe { appState.imageCache.images } onChange: { [weak self] _ in self?.publish() },
            ObservationLoop.observe { appState.isSetUp } onChange: { [weak self] _ in self?.publish() },
        ]
        publish()
    }

    private func receive(_ text: String) {
        guard !isInvalidated, let data = text.data(using: .utf8),
              let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = command["token"] as? String, token == session.token,
              let number = command["pid"] as? NSNumber,
              number.int64Value > 1, number.int64Value <= Int64(Int32.max),
              let action = command["action"] as? String else { return }
        let pid = number.int32Value
        if action == "hello" {
            guard kill(pid, 0) == 0, session.join(pid: pid, token: token) else { return }
            if exits[pid] == nil {
                let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
                source.setEventHandler { [weak self] in
                    Task { @MainActor in self?.leave(pid) }
                }
                exits[pid] = source
                source.resume()
            }
            if !exportsRing {
                exportsRing = true
                status.setExternalImagesHandler { [weak self] light, dark in
                    self?.writeRing(light: light, dark: dark)
                }
            }
            publish()
            return
        }
        guard session.clients.contains(pid) else { return }
        switch action {
        case "ready":
            guard session.ready(pid: pid, token: token) else { return }
            updatePresentation()
            publish()
        case "leave": leave(pid)
        case "ring":
            guard let point = command["point"] as? [String: Double],
                  let x = point["x"], let y = point["y"], x.isFinite, y.isFinite else { return }
            status.togglePopover(at: CGRect(x: x - ringSize.width / 2, y: y - 11, width: ringSize.width, height: 22))
        case "settings":
            guard let appState else { return }
            if !appState.openPermissionsWindowIfNeeded() {
                appState.navigationState.settingsNavigationIdentifier = .systemStatus
                appState.activate(for: .settings)
                appState.openWindow(.settings)
            }
        case "toggle":
            appState?.menuBarManager.section(withName: .hidden)?.toggle(isUserRequest: true)
        case "activate":
            guard let id = command["item"] as? String, let item = items[id],
                  let appState, appState.isSetUp else { return }
            if #available(macOS 27.0, *) {
                let button: CGMouseButton = command["button"] as? String == "right" ? .right : .left
                let display = (command["display"] as? NSNumber)?.uint32Value
                Task { await ItemClicker27.click(item: item, mouseButton: button, shelfDisplayID: display, appState: appState) }
            }
        default: break
        }
    }

    private func leave(_ pid: Int32) {
        exits.removeValue(forKey: pid)?.cancel()
        session.leave(pid: pid)
        if session.clients.isEmpty {
            exportsRing = false
            status.setExternalImagesHandler(nil)
            status.dismissPopover()
        }
        updatePresentation()
        publish()
    }

    private func updatePresentation() {
        controlItem?.setPresentedExternally(session.isPresented)
        if #available(macOS 27.0, *), let appState {
            let keys = session.isPresented ? Set(items.values.filter { $0.canBeHidden }.compactMap(\.layoutKey27)) : []
            appState.concealer27.setExternalBarItems(keys.subtracting([Bundle.main.bundleIdentifier ?? ""]))
        }
    }

    private func writeRing(light: NSImage, dark: NSImage) {
        ringSize = light.size
        do {
            try writeImage(light, name: "ring-light.png")
            try writeImage(dark, name: "ring-dark.png")
            publish()
        } catch { /* Leave the native icon available until a complete export exists. */ }
    }

    private func writeImage(_ image: NSImage, name: String) throws {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else { return }
        try writeIfChanged(data, to: directory.appendingPathComponent(name))
    }

    private func writeIfChanged(_ data: Data, to url: URL) throws {
        if (try? Data(contentsOf: url)) == data { return }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func publish() {
        guard !isInvalidated, let appState else { return }
        var rows: [[String: Any]] = []
        if !session.clients.isEmpty {
            // Window IDs are scoped to this running session, never saved as layout keys.
            let managed = appState.itemManager.itemCache.managedItems
                .filter { !$0.isControlItem && !$0.isSystemClone }.prefix(128)
            items = Dictionary(managed.map { (String($0.windowID), $0) }, uniquingKeysWith: { first, _ in first })
            var seen: Set<String> = []
            for item in managed {
                let id = String(item.windowID)
                guard seen.insert(id).inserted else { continue }
                let name = "item-\(id).png"
                let image = appState.imageCache.images[item.tag]?.nsImage ?? item.sourceApplication?.icon
                if let image { try? writeImage(image, name: name) }
                rows.append(["id": id, "name": String(item.displayName.prefix(160)),
                             "image": image == nil ? "" : name, "w": min(max(item.bounds.width, 16), 40)])
            }
        } else { items.removeAll() }
        let snapshot: [String: Any] = [
            "version": 1, "token": session.token, "pid": ProcessInfo.processInfo.processIdentifier,
            "clients": session.clients.sorted(), "items": rows, "ready": appState.isSetUp,
            "ringWidth": ringSize.width, "ringHeight": ringSize.height,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]) {
            try? writeIfChanged(data, to: directory.appendingPathComponent("bridge.json"))
        }
        updatePresentation()
        DistributedNotificationCenter.default().postNotificationName(Self.changedName, object: nil,
                                                                    userInfo: nil, deliverImmediately: true)
    }

    func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observations.forEach { $0.cancel() }
        observations.removeAll()
        exits.values.forEach { $0.cancel() }
        exits.removeAll()
        status.setExternalImagesHandler(nil)
        controlItem?.setPresentedExternally(false)
        if #available(macOS 27.0, *) { appState?.concealer27.setExternalBarItems([]) }
        // A stopped app must not leave a previous session looking usable.
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("bridge.json"))
    }
}
