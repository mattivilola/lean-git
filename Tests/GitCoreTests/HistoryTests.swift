import Testing
import Foundation
@testable import GitCore

extension Fixture {
    func diverge(conflict:Bool = true) throws -> Reference {
        try setupRemote()
        try git("switch","master")
        try write("destination\n",conflict ? "a.txt" : "destination.txt")
        try git("add",".")
        try git("commit","-m","Destination changes")
        try git("switch","agent/ui")
        return Reference(name:"refs/heads/master",oid:try tip("master"))
    }
}

@Test func previewReplayAndFixup() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let base = try f.diverge(conflict:false)
    try f.write("second","second")
    try f.git("add",".")
    try f.git("commit","-m","Second")
    let repo = f.repo
    let original = try repo.headRef()
    let plan = try repo.historyPlan(.rebase,owner:original,target:base)
    #expect(plan.steps.count == 2)
    var steps = plan.steps
    steps[1].fixup = true
    #expect(throws:GitFailure.self) { try repo.beginHistory(plan,replay:[steps[0]]) }
    _ = try repo.beginHistory(plan,replay:steps)
    #expect(try f.tip("HEAD^") == base.oid)
    #expect(try f.git("show","HEAD:second") == Data("second".utf8))
    #expect(try f.git("show","HEAD:a.txt") == Data("reviewed".utf8))
    #expect(try f.git("for-each-ref","--format=%(objectname)","refs/lean-git/history") == Data((original.oid+"\n").utf8))
}

@Test func rebaseConflictAcrossRestart() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let base = try f.diverge()
    let original = try f.repo.headRef()
    _ = try f.repo.beginHistory(f.repo.historyPlan(.rebase,owner:original,target:base))
    let repo = Repository(f.path.path)
    let step = try repo.progress()
    #expect(step.action == .rebase)
    #expect(step.files == ["a.txt"])
    #expect(step.backup != nil)
    #expect(throws:GitFailure.self) { try repo.finishHistory(step,abort:false) }
    let file = try repo.conflict("a.txt",state:step)
    #expect(file.ours == "destination\n")
    #expect(file.theirs == "reviewed")
    #expect(file.base == "base")
    #expect(throws:GitFailure.self) { try repo.resolve(file,result:file.working) }
    try f.write("another editor","a.txt")
    #expect(throws:GitFailure.self) { try repo.resolve(file,result:"stale") }
    try repo.resolve(repo.conflict("a.txt",state:step),result:"combined\n")
    #expect(throws:GitFailure.self) { try repo.finishHistory(step,abort:false) }
    _ = try repo.finishHistory(repo.progress(),abort:false)
    #expect(try f.tip("HEAD^") == base.oid)
    #expect(try f.git("show","HEAD:a.txt") == Data("combined\n".utf8))
    #expect(try repo.headRef().name == original.name)
}

@Test func localMergeContinueAndAbort() throws {
    for abort in [false,true] {
        let f = try Fixture()
        defer { try? f.remove() }
        let base = try f.diverge()
        let repo = f.repo
        let owner = try repo.headRef()
        _ = try repo.beginHistory(repo.historyPlan(.merge,owner:owner,target:base))
        let step = try repo.progress()
        #expect(step.action == .merge)
        if !abort {
            let item = try repo.conflict("a.txt",state:step)
            try repo.resolve(item,result:"resolved\n")
        }
        _ = try repo.finishHistory(repo.progress(),abort:abort)
        if abort { #expect(try repo.headRef() == owner) }
        else { #expect(try f.tip("HEAD^2") == base.oid) }
        #expect(try repo.statusBytes().isEmpty)
    }
}

@Test func refuseDirtyOrMovedHistory() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let base = try f.diverge()
    let head = try f.repo.headRef()
    let plan = try f.repo.historyPlan(.rebase,owner:head,target:base)
    try f.write("unsaved","file")
    #expect(throws:GitFailure.self) { try f.repo.beginHistory(plan) }
    try f.git("add","file")
    try f.git("commit","-m","New tip")
    #expect(throws:GitFailure.self) { try f.repo.beginHistory(plan) }
    #expect(try f.tip("HEAD^") == head.oid)
}

@Test func blameAndFollowLiteralPath() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let name = "-odd [name].txt"
    try f.git("mv","--","a.txt",name)
    try f.git("commit","-m","Rename")
    let tip = try f.tip("HEAD")
    try f.write("new uncommitted text",name)
    let rows = try f.repo.attribution(name,at:tip)
    #expect(rows.first?.content == "base")
    #expect(rows.first?.author == "Review")
    #expect(try rows.first?.commit == f.tip("HEAD^"))
    #expect(try f.repo.fileHistory(name,at:tip).map(\.subject) == ["Rename","Initial"])
    #expect(try f.repo.lookupCommit(tip).subject == "Rename")
}

@Test func pickThenRevert() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let id = try f.tip("HEAD")
    try f.git("switch","master")
    let repo = f.repo
    _ = try repo.beginHistory(repo.historyPlan(.pick,owner:repo.headRef(),commit:id))
    #expect(try f.git("show","HEAD:a.txt") == Data("reviewed".utf8))
    _ = try repo.beginHistory(repo.historyPlan(.revert,owner:repo.headRef(),commit:f.tip("HEAD")))
    #expect(try f.git("show","HEAD:a.txt") == Data("base".utf8))
}

@Test func protectIgnoredCheckoutAndStagedWork() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let base = try f.diverge(conflict:false)
    let repo = f.repo
    let original = try repo.headRef()
    try f.write("destination.txt\n",".git/info/exclude")
    try f.write("local secrets","destination.txt")
    #expect(throws:GitFailure.self) { try repo.beginHistory(repo.historyPlan(.rebase,owner:original,target:base)) }
    #expect(try repo.headRef() == original)
    #expect(try String(contentsOf:f.path.appending(path:"destination.txt"),encoding:.utf8) == "local secrets")
}

@Test func unrelatedIndexEntryBlocksAbortAndContinue() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let base = try f.diverge()
    let repo = f.repo
    _ = try repo.beginHistory(repo.historyPlan(.rebase,owner:repo.headRef(),target:base))
    let state = try repo.progress()
    try repo.resolve(repo.conflict("a.txt",state:state),result:"combined\n")
    try f.write("precious","other")
    try f.git("add","other")
    let next = try repo.progress()
    #expect(throws:GitFailure.self) { try repo.finishHistory(next,abort:true) }
    #expect(throws:GitFailure.self) { try repo.finishHistory(next,abort:false) }
    #expect(try f.git("show",":other") == Data("precious".utf8))
    try f.git("restore","--staged","other")
    try f.git("stash","push","-u","--","other")
    _ = try repo.finishHistory(repo.progress(),abort:true)
    #expect(try repo.headRef().name == "refs/heads/agent/ui")
}

@Test func splitPatchPreservesHeadersAndMissingLines() {
    let rows = SplitLine.align(["--- a/file","+++ b/file","@@ -1,3 +1,2 @@","-first","-second","+new"," same","@@ -8 +7 @@","+last"])
    #expect(rows.count == 8)
    #expect(!rows[0].changed)
    #expect(rows[3].left == "-first" && rows[3].right == "+new")
    #expect(rows[4].left == "-second" && rows[4].right == nil)
    #expect(rows[5].left == " same" && rows[5].right == " same")
    #expect(rows[7].left == nil && rows[7].right == "+last")
}
