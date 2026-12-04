import Testing
@testable import HolzBarCore

@Suite("External bar presentation leases")
struct ExternalBarSessionTests {
    @Test func onlyReadyClientsTakePresentation() {
        var session = ExternalBarSession(token: "current")
        let accepted1 = session.join(pid: 101, token: "previous")
        #expect(!accepted1)
        let accepted2 = session.ready(pid: 101, token: "current")
        #expect(!accepted2)
        let accepted3 = session.join(pid: 101, token: "current")
        #expect(accepted3)
        #expect(!session.isPresented)
        let accepted4 = session.ready(pid: 101, token: "current")
        #expect(accepted4)
        #expect(session.isPresented)
        session.leave(pid: 101)
        #expect(!session.isPresented)
    }

    @Test func lastDisplayProcessRestoresNativePresentation() {
        var session = ExternalBarSession(token: "current")
        for pid: Int32 in [101, 102] {
            let accepted5 = session.join(pid: pid, token: "current")
            #expect(accepted5)
            let accepted6 = session.ready(pid: pid, token: "current")
            #expect(accepted6)
        }
        session.leave(pid: 101)
        #expect(session.isPresented)
        session.leave(pid: 102)
        #expect(!session.isPresented)
        #expect(session.clients.isEmpty)
    }

    @Test func invalidPIDCannotHideNativeControls() {
        var session = ExternalBarSession(token: "current")
        let accepted7 = session.join(pid: 0, token: "current")
        #expect(!accepted7)
        let accepted8 = session.join(pid: -1, token: "current")
        #expect(!accepted8)
        #expect(!session.isPresented)
    }
}
