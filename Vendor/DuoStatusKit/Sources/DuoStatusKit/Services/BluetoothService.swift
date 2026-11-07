import Foundation
import IOBluetooth

@MainActor
final class BluetoothService {
    var onStatusChange: ((BluetoothStatus) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private let readQueue = DispatchQueue(label: "com.logimox.LogiHide.bluetooth-status", qos: .utility)
    private var refreshTask: Task<Void, Never>?
    private var needsRefresh = false

    func start() {
        guard observers.isEmpty else { return }

        let center = NotificationCenter.default
        let names = [
            Notification.Name.IOBluetoothHostControllerPoweredOn,
            Notification.Name.IOBluetoothHostControllerPoweredOff
        ]

        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        }

        refresh()
    }

    func refresh() {
        guard refreshTask == nil else {
            needsRefresh = true
            return
        }

        refreshTask = Task { [weak self, readQueue] in
            // A slow Bluetooth controller must not hold up the menu bar or app startup.
            let status = await withCheckedContinuation { continuation in
                readQueue.async {
                    continuation.resume(returning: Self.readStatus())
                }
            }
            guard let self else { return }
            refreshTask = nil
            onStatusChange?(status)
            if needsRefresh {
                needsRefresh = false
                refresh()
            }
        }
    }

    private nonisolated static func readStatus() -> BluetoothStatus {
        guard let controller = IOBluetoothHostController.default() else {
            return .unavailable
        }

        return BluetoothStatus(
            isAvailable: true,
            isPoweredOn: controller.powerState == kBluetoothHCIPowerStateON
        )
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
