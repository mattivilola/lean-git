import Testing
@testable import GitCore

@Test func toolbarUsesRecordedDivergenceAndKeepsExactAccessibleCounts() {
    func state(_ ahead:Int, _ behind:Int, gone:Bool = false) -> SyncIndicator {
        SyncIndicator(Overview(files:2, conflicts:false, tracking:Tracking(upstream:"origin/staging", ahead:ahead, behind:behind, gone:gone)))
    }
    #expect(SyncIndicator(nil) == .checking)
    #expect(SyncIndicator(Overview(files:0, conflicts:false, tracking:nil)) == .untracked)
    #expect(state(0,0,gone:true) == .missing)
    #expect(state(0,0) == .even)
    #expect(state(0,6) == .pull(6))
    #expect(state(1,0) == .push(1))
    #expect(state(12,103) == .diverged(incoming:103, outgoing:12))
    #expect(state(12,103).hint.contains("103 incoming, 12 outgoing"))
    #expect(SyncIndicator.count(99) == "99")
    #expect(SyncIndicator.count(103) == "99+")
}
