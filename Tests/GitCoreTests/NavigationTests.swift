import Foundation
import Testing
@testable import GitCore

@Test func trackedTipWinsOverCoincidentAgentBranches() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let head = try f.repo.snapshot().current
    try f.git("switch","-c","co/work")
    for i in 1...6 { try f.git("commit","--allow-empty","-m","Change \(i)") }
    try f.git("branch","agent/other")
    try f.git("update-ref","refs/remotes/origin/staging","HEAD")
    try f.git("switch",head.label)
    let graph = try f.repo.snapshot()
    let tracking = Tracking(upstream:"origin/staging",ahead:0,behind:6,gone:false)
    let upstream = try #require(graph.upstream(tracking))
    let label = try #require(graph.tipLabel(upstream.oid,tracking:tracking))
    #expect(label.name == "origin/staging")
    #expect(label.symbols == ["cloud"])
    #expect(label.distance == "+6")
    #expect(label.extra == 2)
    #expect(label.description.contains("co/work"))
    let current = try #require(graph.tipLabel(head.oid,tracking:tracking))
    #expect(current.distance == "↓6")
    #expect(current.symbols.contains("laptopcomputer"))
    #expect(graph.commits.firstIndex(where:{ $0.id == head.oid }) == 6)
    #expect(graph.upstream(Tracking(upstream:"origin/staging",ahead:0,behind:0,gone:true)) == nil)
}

@Test func coincidentTipsAreOneLabelAndTrackingIsNotInferredFromNames() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("update-ref","refs/remotes/company/delivery","HEAD")
    let graph = try f.repo.snapshot()
    let t = Tracking(upstream:"company/delivery",ahead:0,behind:0,gone:false)
    let current = try #require(graph.tipLabel(graph.current.oid,tracking:t))
    #expect(current.symbols.contains("cloud"))
    #expect(current.distance.isEmpty)
    #expect(current.description.contains("company/delivery"))
    #expect(graph.tipLabel(graph.current.oid,tracking:nil)?.symbols.contains("cloud") == false)
    #expect(Tracking(upstream:"company/delivery",ahead:3,behind:6,gone:false).arrows == "↑3 ↓6")
}

@Test func sidebarReordersBothWaysAndRestoresEmptyDisclosure() {
    var layout = SidebarLayout()
    #expect(layout.open == [.local,.worktrees])
    layout.move(.tags,onto:.local)
    #expect(layout.order == [.tags,.local,.worktrees,.remotes])
    layout.move(.local,onto:.remotes)
    layout.open = []
    #expect(layout == SidebarLayout(order:layout.order.map(\.rawValue),open:[]))
    #expect(layout.order == [.tags,.worktrees,.remotes,.local])
    #expect(SidebarLayout(order:["Remotes","Remotes","old"]).order == [.remotes,.local,.worktrees,.tags])
}

@Test func nextUnreadRespectsDestinationAndSkipsReviewedOrMovedBranches() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("commit","--allow-empty","-m","New work")
    try f.git("branch","co/a")
    try f.git("branch","co/b")
    let graph = try f.repo.snapshot()
    let target = try #require(graph.branch(named:"refs/heads/master"))
    let source = try #require(graph.branch(named:"refs/heads/agent/ui"))
    let a = try #require(graph.branch(named:"refs/heads/co/a"))
    let b = try #require(graph.branch(named:"refs/heads/co/b"))
    let queue = ReviewQueue(target:target,sources:[b,source,a])
    let review = try f.repo.compare(source,into:target)
    var marks = ReviewLedger()
    #expect(queue.next(after:review,marks:marks,in:graph) == a)
    marks.record(try f.repo.compare(a,into:target),reviewed:true)
    #expect(queue.next(after:review,marks:marks,in:graph) == b)
    try f.git("branch","-f","co/b","master")
    let moved = try f.repo.snapshot()
    #expect(queue.next(after:review,marks:marks,in:moved) == nil)
    try f.git("branch","-f","master","HEAD")
    let changed = try f.repo.snapshot()
    #expect(queue.next(after:review,marks:ReviewLedger(),in:changed) == nil)
}

@Test func sidebarPreferencesSurviveReopeningAndStayWithTheCheckout() throws {
    let suite = "LeanGitTests-"+UUID().uuidString
    let store = try #require(UserDefaults(suiteName:suite))
    defer { store.removePersistentDomain(forName:suite) }
    var layout = SidebarLayout()
    layout.move(.tags,onto:.local)
    layout.open = [.tags,.remotes]
    layout.save(checkout:"one",defaults:store)
    let reopened = try #require(UserDefaults(suiteName:suite))
    #expect(SidebarLayout(checkout:"one",defaults:reopened) == layout)
    #expect(SidebarLayout(checkout:"two",defaults:reopened) == SidebarLayout())
    layout.open = []
    layout.save(checkout:"one",defaults:store)
    #expect(SidebarLayout(checkout:"one",defaults:reopened).open.isEmpty)
}

@Test func quickActionsRememberOnlyValidLocalPairsForTheSameBranch() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("branch","staging")
    try f.git("update-ref","refs/remotes/origin/staging","HEAD")
    let graph = try f.repo.snapshot()
    let owner = "refs/heads/agent/ui", stage = "refs/heads/staging", master = "refs/heads/master"
    let pair = graph.branchPair(saved:[owner,stage,master],preferredTarget:stage)
    #expect(pair.0 == stage && pair.1 == master)
    for saved in [[],[owner],[master,stage,master],[owner,stage,stage],
                  [owner,stage,"refs/heads/deleted"],[owner,"refs/remotes/origin/staging",master]] {
        let fallback = graph.branchPair(saved:saved,preferredTarget:owner)
        #expect(fallback.0 == owner && fallback.1 == master)
    }
    #expect(graph.branchPair(saved:[],preferredTarget:stage).1 == stage)
}

@Test func workingFilesAreLimitedToRegularFilesInThisCheckout() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.write("hello","name #1 %.swift")
    try FileManager.default.createSymbolicLink(atPath:f.path.path+"/alias",withDestinationPath:"a.txt")
    try FileManager.default.createSymbolicLink(atPath:f.path.path+"/outside",withDestinationPath:"/tmp")
    let repo = f.repo
    #expect(repo.workingFile("name #1 %.swift")?.path == repo.path+"/name #1 %.swift")
    for path in ["missing","",".git",".git/config","../a.txt","alias","outside/"+f.path.lastPathComponent+"/a.txt"] {
        #expect(repo.workingFile(path) == nil)
    }
}
