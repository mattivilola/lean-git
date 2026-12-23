import Foundation
import Testing
@testable import GitCore

@Test func collapsibleBranches() {
    func ref(_ name:String) -> Reference { Reference(name:"refs/"+name,oid:"abc") }
    let tree = BranchFolders(["heads/feature/app/dialog","heads/feature/b","heads/main","heads/fly"].map(ref))
    #expect(tree.rows(expanded:[],query:"").map(\.title) == ["feature","fly","main"])
    #expect(tree.rows(expanded:["refs/heads/feature"],query:"").map(\.title) == ["feature","app","b","fly","main"])
    #expect(tree.rows(expanded:[],query:"DIAL").map(\.title) == ["feature","app","dialog"])
    let remotes = BranchFolders(["remotes/origin/feature/two","remotes/upstream/main"].map(ref))
    #expect(remotes.rows(expanded:[],query:"").map(\.title) == ["origin","upstream"])
    #expect(remotes.rows(expanded:["refs/remotes/origin"],query:"").map(\.count) == [1,1,1])
}

@Test func indexAndCommit() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    let name = "-odd [file]\nname"
    try f.write("first",name)
    try f.write("other","a.txt")
    var copy = try repo.workingCopy()
    let edit = try #require(copy.edits.first { $0.path == name })
    let original = try repo.preview(edit,in:copy)
    try f.write("changed",name)
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,preview:original) }
    try repo.changeIndex(copy,preview:repo.preview(edit,in:copy))
    copy = try repo.workingCopy()
    #expect(copy.stagedPatch.contains("changed"))
    try f.write("keep",name)
    try f.git("add","a.txt")
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"stale") }
    let both = try repo.workingCopy()
    try repo.changeIndex(both,preview:repo.preview(#require(both.edits.first { $0.path == "a.txt" }),in:both))
    let final = try repo.workingCopy()
    let id = try repo.commit(final,message:"Reviewed file")
    #expect(try f.tip("HEAD") == id)
    #expect(try f.git("show","HEAD:"+name) == Data("changed".utf8))
    #expect(try f.git("show","HEAD:a.txt") == Data("reviewed".utf8))
    #expect(try repo.workingCopy().edits.count == 2)
}

@Test func partialIndex() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let original = (0..<30).map { "row \($0)\n" }.joined()
    try f.write(original,"a.txt")
    try f.git("commit","-am","many lines")
    let modified = original.replacingOccurrences(of:"row 2\n",with:"first\n").replacingOccurrences(of:"row 24\n",with:"last\n")
    try f.write(modified,"a.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let diff = try repo.preview(#require(copy.edits.first),in:copy)
    #expect(diff.hunks.count == 2)
    try repo.changeIndex(copy,preview:diff,hunk:1)
    let mid = try repo.workingCopy()
    #expect(mid.stagedPatch.contains("+last"))
    #expect(!mid.stagedPatch.contains("+first"))
    let reverse = try repo.preview(#require(mid.edits.first { $0.staged }),in:mid)
    try repo.changeIndex(mid,preview:reverse,hunk:0)
    #expect(try repo.workingCopy().stagedPatch.isEmpty)
    #expect(try Data(contentsOf:f.path.appending(path:"a.txt")) == Data(modified.utf8))
}

@Test func publishAndPull() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    let original = try repo.headRef()
    let created = try repo.createBranch("review/test",from:original)
    #expect(try repo.headRef() == original)
    #expect(created.oid == original.oid)
    let plan = try repo.prepareSync(original)
    #expect(plan.remoteOID == nil)
    _ = try repo.sync(plan)
    #expect(try f.tip("origin/agent/ui") == original.oid)
    #expect(try f.tip("@{upstream}") == original.oid)
    try f.write("second","a.txt")
    try f.git("commit","-am","second")
    let next = try repo.headRef()
    let push = try repo.prepareSync(next)
    #expect(push.outgoing == 1)
    _ = try repo.sync(push)
    #expect(try f.tip("origin/agent/ui") == next.oid)
    try f.git("switch","master")
    let master = try repo.headRef()
    try f.git("push","origin","agent/ui:master")
    _ = try repo.fetch(master)
    let pull = try repo.prepareSync(master)
    #expect(pull.incoming == 2)
    try f.write("unsaved","a.txt")
    #expect(throws:GitFailure.self) { try repo.sync(pull) }
    try f.write("base","a.txt")
    _ = try repo.sync(pull)
    #expect(try f.tip("HEAD") == next.oid)
}

@Test func stashAndRestore() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.dirty()
    let before = try f.state()
    let repo = f.repo
    _ = try repo.stash(repo.workingCopy())
    #expect(try repo.workingCopy().edits.isEmpty)
    _ = try repo.restoreCurrentSave()
    #expect(try f.state() == before)
}

@Test func rejectChangedUpstream() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    let plan = try repo.prepareSync(repo.headRef())
    try f.git("push","origin","master:refs/heads/agent/ui")
    #expect(throws:GitFailure.self) { try repo.sync(plan) }
    #expect(try f.tip("origin/agent/ui") == f.tip("master"))
}

@Test func conflictAndDivergenceDoNotWrite() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    try f.git("switch","master")
    try f.write("local","a.txt")
    try f.git("commit","-am","local")
    let owner = try repo.headRef()
    try f.git("push","origin","agent/ui:master")
    guard case .review(let plan) = try repo.syncCurrent(owner) else { Issue.record("Divergence needs review"); return }
    #expect(plan.incoming == 1 && plan.outgoing == 1)
    #expect(throws:GitFailure.self) { try repo.sync(plan) }
    #expect(try repo.headRef() == owner)
    #expect(throws:GitFailure.self) { try f.git("merge","--no-edit","agent/ui") }
    let copy = try repo.workingCopy()
    #expect(copy.conflicts)
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"do not commit") }
    #expect(throws:GitFailure.self) { try repo.stash(copy) }
    #expect(try repo.headRef() == owner)
}

@Test func rejectedHookKeepsIndex() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.dirty()
    let repo = f.repo
    let snapshot = try repo.workingCopy()
    let hook = f.path.appending(path:".git/hooks/pre-commit")
    try f.write("#!/bin/sh\nexit 1\n",".git/hooks/pre-commit")
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:hook.path)
    #expect(throws:GitFailure.self) { try repo.commit(snapshot,message:"will fail") }
    #expect(try repo.headRef() == snapshot.branch)
    #expect(try repo.workingCopy().stagedPatch == snapshot.stagedPatch)
}

@Test func repositoryTabOrder() {
    struct Tab:Identifiable { let id: Int }
    var tabs = (1...7).map(Tab.init)
    RepositoryOrder.move(&tabs,id:1,relativeTo:7,after:true)
    #expect(tabs.map(\.id) == [2,3,4,5,6,7,1])
    RepositoryOrder.move(&tabs,id:5,relativeTo:2,after:false)
    #expect(tabs.map(\.id) == [5,2,3,4,6,7,1])
    RepositoryOrder.move(&tabs,id:2,relativeTo:6,after:false)
    #expect(tabs.map(\.id) == [5,3,4,2,6,7,1])
    RepositoryOrder.move(&tabs,id:7,relativeTo:3,after:true)
    for (a,b) in [(7,7),(99,2),(4,88),(7,4)] {
        RepositoryOrder.move(&tabs,id:a,relativeTo:b,after:false)
    }
    #expect(tabs.map(\.id) == [5,3,7,4,2,6,1])
}

@Test func lineIndexAndAmend() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    let original = (0..<26).map { "row \($0)\n" }.joined()
    try f.write(original,"a.txt")
    try f.git("commit","-am","Original lines")
    let owner = try repo.headRef()
    let parent = try f.tip("HEAD^")
    let modified = original.replacingOccurrences(of:"row 2\n",with:"first\nextra\n")
        .replacingOccurrences(of:"row 22\n",with:"new\nmore\n")
    try f.write(modified,"a.txt")
    func line(_ value:String,_ staged:Bool) throws {
        let copy = try repo.workingCopy()
        let edit = try #require(copy.edits.first { $0.staged == staged })
        let diff = try repo.preview(edit,in:copy)
        let index = try #require(diff.diff.components(separatedBy:"\n").firstIndex(of:value))
        try repo.changeIndex(copy,preview:diff,line:index)
    }
    try line("+more",false)
    #expect(try f.git("show",":a.txt") == Data(original.replacingOccurrences(of:"row 22\n",with:"row 22\nmore\n").utf8))
    try line("+more",true)
    #expect(try repo.workingCopy().stagedPatch.isEmpty)
    try line("-row 22",false)
    #expect(try f.git("show",":a.txt") == Data(original.replacingOccurrences(of:"row 22\n",with:"").utf8))
    try line("-row 22",true)
    #expect(try repo.workingCopy().stagedPatch.isEmpty)
    #expect(try repo.recentMessages(owner).first == "Original lines")
    let copy = try repo.workingCopy()
    let amended = try repo.commit(copy,message:"Better message",amend:true)
    #expect(amended != owner.oid)
    #expect(try f.tip("HEAD^") == parent)
    #expect(try repo.recentMessages(repo.headRef()).first == "Better message")
    #expect(try f.git("for-each-ref","--format=%(objectname)","refs/lean-git/history") == Data((owner.oid+"\n").utf8))
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"stale",amend:true) }
    #expect(try Data(contentsOf:f.path.appending(path:"a.txt")) == Data(modified.utf8))
}

@Test func syncOnlyFastForwardsCleanTrackedIncoming() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    let topic = try repo.headRef()
    guard case .review(let publish) = try repo.syncCurrent(topic) else { Issue.record("Published without review"); return }
    #expect(publish.firstPush && publish.remoteOID == nil)
    try f.git("push","origin","agent/ui:master")
    try f.git("switch","master")
    let base = try repo.headRef()
    try f.git("branch","--unset-upstream")
    guard case .review(let proposed) = try repo.syncCurrent(base) else { Issue.record("Used an unconfigured upstream"); return }
    #expect(proposed.firstPush && proposed.incoming == 1)
    try f.git("branch","--set-upstream-to=origin/master")
    try f.write("unsaved","untracked")
    guard case .review(let blocked) = try repo.syncCurrent(base) else { Issue.record("Pulled with edits"); return }
    #expect(blocked.pullBlockedByEdits)
    #expect(try repo.headRef() == base)
    try f.delete("untracked")
    guard case .fastForwarded = try repo.syncCurrent(base) else { Issue.record("Expected a direct pull"); return }
    #expect(try repo.headRef().oid == topic.oid)
    try f.git("commit","--allow-empty","-m","local")
    guard case .review(let outgoing) = try repo.syncCurrent(repo.headRef()) else { Issue.record("Pushed without review"); return }
    #expect(outgoing.outgoing == 1 && outgoing.incoming == 0)
    #expect(try f.tip("origin/master") == topic.oid)
}
