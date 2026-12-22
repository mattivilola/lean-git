import Foundation
import Testing
@testable import GitCore

@Test func inboxFollowsReachabilityAndDeduplicatesOnlyMatchingRemoteTips() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("commit","--allow-empty","-m","Draft UI")
    try f.git("branch","ordinary")
    try f.git("branch","feature/in-tree")
    try f.git("worktree","add","linked","feature/in-tree")
    try f.git("update-ref","refs/remotes/origin/agent/ui","HEAD")
    try f.git("update-ref","refs/remotes/origin/co/agent","HEAD")
    try f.git("symbolic-ref","refs/remotes/origin/HEAD","refs/remotes/origin/co/agent")
    try f.git("tag","irrelevant")
    try f.git("branch","codex/merged","master")
    let snap = try f.repo.snapshot(count:1)
    let target = try #require(snap.branch(named:"refs/heads/master"))
    try f.write("leave untouched","a.txt")
    let index = try f.index()
    let (inbox,calls) = try traced { try f.repo.inbox(into:target,trees:snap.trees) }
    #expect(calls.count == 2)
    #expect(Set(inbox.map(\.source.short)) == ["agent/ui","ordinary","feature/in-tree","origin/co/agent"])
    #expect(Set(inbox.filter(\.agent).map(\.source.short)) == ["agent/ui","feature/in-tree","origin/co/agent"])
    #expect(inbox.allSatisfy { $0.subject == "Draft UI" })
    #expect(try f.index() == index)
    #expect(try String(contentsOf:f.path.appending(path:"a.txt"),encoding:.utf8) == "leave untouched")
    try f.git("commit","--allow-empty","-m","Revised UI")
    let changed = try f.repo.inbox(into:target,trees:snap.trees)
    #expect(changed.contains { $0.source.short == "origin/agent/ui" })
    try f.git("branch","-f","master","HEAD")
    #expect(throws: GitFailure.self) { try f.repo.inbox(into:target,trees:snap.trees) }
    let fresh = try #require(f.repo.snapshot().branch(named:target.name))
    #expect(try f.repo.inbox(into:fresh,trees:snap.trees).isEmpty)
}

@Test func reviewMarksAreExplicitAndDestinationSpecific() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("branch","staging")
    try f.git("commit","--allow-empty","-m","First")
    let snap = try f.repo.snapshot()
    let source = try #require(snap.branch(named:"refs/heads/agent/ui"))
    let target = try #require(snap.branch(named:"refs/heads/master"))
    let staging = try #require(snap.branch(named:"refs/heads/staging"))
    let review = try f.repo.compare(source,into:target)
    var marks = ReviewLedger()
    #expect(marks.state(source,into:target) == .new)
    marks.record(review,reviewed:true)
    var restored = try JSONDecoder().decode(ReviewLedger.self,from:JSONEncoder().encode(marks))
    #expect(restored.state(source,into:target) == .reviewed)
    #expect(restored.state(source,into:staging) == .new)
    try f.git("commit","--allow-empty","-m","Second")
    let tip = try #require(f.repo.snapshot().branch(named:source.name))
    #expect(restored.state(tip,into:target) == .changed)
    #expect(throws:GitFailure.self) { try f.repo.validate([source,target]) }
    let revised = try f.repo.compare(tip,into:target)
    restored.record(revised,reviewed:true)
    #expect(restored.state(tip,into:target) == .reviewed)
    restored.record(revised,reviewed:false)
    #expect(restored.state(tip,into:target) == .new)
}
