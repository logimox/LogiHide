import Foundation

/// A presentation lease never changes the user's saved menu-bar layout.
nonisolated struct ExternalBarSession {
    let token: String
    private(set) var clients: Set<Int32> = []
    private(set) var readyClients: Set<Int32> = []
    var isPresented: Bool { !readyClients.isEmpty }

    mutating func join(pid: Int32, token: String) -> Bool {
        guard pid > 1, self.token == token else { return false }
        clients.insert(pid)
        return true
    }

    mutating func ready(pid: Int32, token: String) -> Bool {
        guard self.token == token, clients.contains(pid) else { return false }
        readyClients.insert(pid)
        return true
    }

    mutating func leave(pid: Int32) {
        clients.remove(pid)
        readyClients.remove(pid)
    }
}
