// LogiHide external bar provider. GPL-3.0; see the repository LICENSE.
import AppKit
import Darwin
import ImageIO

@MainActor
final class Provider {
    private let pid = ProcessInfo.processInfo.processIdentifier
    private let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/LogiHide/OmniWMBridge", isDirectory: true)
    private let widget: URL
    private var token = ""
    private var joined = false
    private var ready = false
    private var lastState: Data?
    private var observers: [NSObjectProtocol] = []
    private var watch: DispatchSourceFileSystemObject?
    private var appExit: DispatchSourceProcess?
    private var copiedImages: [String: (date: Date?, size: Int)] = [:]

    init() {
        widget = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OMNIWM_WIDGET_DIR"]
                     ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path)
    }

    func start() throws {
        guard ProcessInfo.processInfo.environment["OMNIWM_PROVIDER_PROTOCOL"] == "1" else {
            throw NSError(domain: "LogiHide.Provider", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Launch this program through OmniShell."])
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: widget.appendingPathComponent("assets"), withIntermediateDirectories: true)
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.logimox.LogiHide.externalBar.changed"), object: nil, queue: .main
        ) { [weak self] _ in DispatchQueue.main.async { self?.refresh() } })
        let descriptor = open(directory.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in self?.refresh() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watch = source
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.logimox.LogiHide")
        if running.isEmpty {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/LogiHide.app"),
                                               configuration: options) { _, error in
                if let error { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)) }
            }
        }
        emit(["state", "snapshot", ["connected": false, "items": []] as [String: Any]])
        refresh()
        // stdin is bounded and read off the AppKit run loop. EOF releases the lease.
        Thread.detachNewThread { [weak self] in
            var buffer = Data()
            while true {
                var bytes = [UInt8](repeating: 0, count: 4096)
                let count = bytes.withUnsafeMutableBytes { Darwin.read(STDIN_FILENO, $0.baseAddress, $0.count) }
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { break }
                buffer.append(contentsOf: bytes.prefix(count))
                while let newline = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    guard line.count <= 65536 else { DispatchQueue.main.async { exit(2) }; return }
                    DispatchQueue.main.async { self?.action(line) }
                }
                if buffer.count > 65536 { DispatchQueue.main.async { exit(2) }; return }
            }
            DispatchQueue.main.async { self?.send("leave"); exit(0) }
        }
    }

    private func refresh() {
        let path = directory.appendingPathComponent("bridge.json")
        guard let size = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 262144,
              let data = try? Data(contentsOf: path),
              let snapshot = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              snapshot["version"] as? Int == 1,
              let nextToken = snapshot["token"] as? String, nextToken.count == 36,
              let server = snapshot["pid"] as? Int32, server > 1, kill(server, 0) == 0 else { return }
        if token != nextToken {
            token = nextToken; joined = false; ready = false
            appExit?.cancel()
            let source = DispatchSource.makeProcessSource(identifier: server, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                self?.joined = false; self?.ready = false; self?.token = ""
                self?.emit(["state", "snapshot", ["connected": false, "items": []] as [String: Any]])
            }
            source.resume()
            appExit = source
            send("hello")
        }
        joined = (snapshot["clients"] as? [Int32])?.contains(pid) == true
        guard joined else { return }
        var state = snapshot
        state.removeValue(forKey: "token")
        state.removeValue(forKey: "clients")
        state.removeValue(forKey: "pid")
        state["connected"] = true
        // ImageRenderer exports pixels at 2x; OmniShell dimensions are points.
        let imageHeight = max((state["ringHeight"] as? Double) ?? 22, 1)
        state["ringWidth"] = ((state["ringWidth"] as? Double) ?? 30) * 22 / imageHeight
        state["ringHeight"] = 22
        do {
            for name in ["ring-light.png", "ring-dark.png"] { try copyImage(name) }
            var rows = [[String: Any]]()
            for var item in (snapshot["items"] as? [[String: Any]] ?? []).prefix(128) {
                if let name = item["image"] as? String, !name.isEmpty {
                    do { try copyImage(name); item["image"] = "assets/" + name }
                    catch { item["image"] = "" }
                }
                rows.append(item)
            }
            state["items"] = rows
            let encoded = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
            if encoded != lastState {
                lastState = encoded
                emit(["state", "snapshot", state])
            }
            if !ready { ready = true; send("ready") }
        } catch { /* No takeover until both ring images are safely installed. */ }
    }

    private func copyImage(_ name: String) throws {
        guard name.hasSuffix(".png"), name.count < 64,
              name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-._".unicodeScalars.contains($0) }),
              !name.contains("..") else { throw CocoaError(.fileReadInvalidFileName) }
        let source = directory.appendingPathComponent(name)
        let metadata = try source.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = metadata.fileSize ?? 0
        guard size > 0, size <= 8 * 1048576 else { throw CocoaError(.fileReadTooLarge) }
        let target = widget.appendingPathComponent("assets").appendingPathComponent(name)
        if let copied = copiedImages[name], copied.date == metadata.contentModificationDate,
           copied.size == size, FileManager.default.fileExists(atPath: target.path) { return }
        var data = try Data(contentsOf: source)
        guard let decoder = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(decoder, 0, nil) as? [CFString: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        // App icons are a fallback when a native status snapshot is unavailable.
        // Their full-resolution representations can exceed the transport limit.
        if width > 256 || height > 256 || data.count > 1048576 {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                          kCGImageSourceThumbnailMaxPixelSize: 128]
            guard let image = CGImageSourceCreateThumbnailAtIndex(decoder, 0, options as CFDictionary),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileReadCorruptFile) }
            data = png
        }
        guard data.count <= 1048576 else { throw CocoaError(.fileReadTooLarge) }
        if (try? Data(contentsOf: target)) != data { try data.write(to: target, options: .atomic) }
        copiedImages[name] = (metadata.contentModificationDate, size)
    }

    private func action(_ line: Data) {
        guard let frame = try? JSONSerialization.jsonObject(with: line) as? [Any], frame.count == 4,
              frame[0] as? String == "action", let id = frame[1] as? String,
              let action = frame[2] as? String, let value = frame[3] as? [String: Any] else { return }
        guard ["ring", "settings", "toggle", "activate", "status"].contains(action) else {
            emit(["result", id, false, "Unknown action"]); return
        }
        guard joined else { emit(["result", id, false, "LogiHide is not connected"]); return }
        var body = value
        let point = NSEvent.mouseLocation
        body["point"] = ["x": point.x, "y": point.y]
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
           let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            body["display"] = display
        }
        if action == "status" { refresh() } else { send(action, body) }
        // Accepted means queued; native menu dismissal can take several seconds.
        emit(["result", id, true, ["accepted": true]])
    }

    private func send(_ action: String, _ value: [String: Any] = [:]) {
        guard !token.isEmpty else { return }
        var body = value
        body["token"] = token; body["pid"] = pid; body["action"] = action
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let command = String(data: data, encoding: .utf8) else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.logimox.LogiHide.externalBar.command"), object: nil,
            userInfo: ["command": command], deliverImmediately: true)
    }

    private func emit(_ frame: [Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: frame), data.count <= 65536 else { return }
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    let provider = Provider()
    do { try provider.start() }
    catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
    RunLoop.main.run()
}
