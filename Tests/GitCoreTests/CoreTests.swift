import Foundation
import Testing
@testable import GitCore

private func traced<T>(_ body:() throws -> T) throws -> (T,[[String]]) {
    let trace = ProcessTrace()
    let value = try Repository.$trace.withValue(trace) { try body() }
    return (value,trace.commands)
}

private func rows(_ count:Int,_ changes:[Int:String] = [:]) -> String {
    (0..<count).map { (changes[$0] ?? "row \($0)")+"\n" }.joined()
}

private extension Fixture {
    func index() throws -> Data { try Data(contentsOf:path.appending(path:".git/index")) }
    func leanRefs() throws -> Data { try git("for-each-ref","refs/lean-git") }
    func executable(_ file:String) throws {
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:path.appending(path:file).path)
    }
    mutating func commit(_ message:String,at time:Int) throws {
        environment = ["GIT_AUTHOR_DATE":"@\(time) +0000","GIT_COMMITTER_DATE":"@\(time) +0000"]
        defer { environment = [:] }
        try git("commit","--allow-empty","-m",message)
    }
}

@Test func processBudgets() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    try f.write(rows(30),"a.txt")
    try f.git("commit","-am","lines")
    try f.write(rows(30,[2:"first",24:"last"]),"a.txt")
    try f.write("new","b.txt")

    var (copy,calls) = try traced { try repo.workingCopy() }
    #expect(calls.count == 1)

    func change(_ path:String,staged:Bool,hunk:Int? = nil,line:String? = nil) throws {
        let edit = try #require(copy.edits.first { $0.path == path && $0.staged == staged })
        let preview = try repo.preview(edit,in:copy)
        let number = try line.map { try #require(preview.patch.lines.firstIndex(of:$0)) }
        let (result,calls) = try traced { try repo.changeIndex(copy,preview:preview,hunk:hunk,line:number) }
        #expect(calls.count <= 8,"\(calls)")
        let fresh = try repo.workingCopy()
        #expect(result.branch == fresh.branch)
        #expect(result.edits == fresh.edits)
        #expect(result.index == fresh.index)
        #expect(result.stagedPatch == fresh.stagedPatch)
        copy = result
    }
    try change("a.txt",staged:false,line:"+first")
    (_,calls) = try traced { try repo.workingCopy() }
    #expect(calls.count == 3)
    try change("a.txt",staged:true,line:"+first")
    try change("a.txt",staged:false,hunk:1)
    try change("a.txt",staged:true,hunk:0)
    try change("a.txt",staged:false)
    try change("a.txt",staged:true)
    try change("b.txt",staged:false)
    try change("b.txt",staged:true)
    try change("a.txt",staged:false)

    let (id,commands) = try traced { try repo.commit(copy,message:"budget") }
    #expect(commands.count <= 9,"\(commands)")
    #expect(try f.tip("HEAD") == id)
}

@Test func statusRecords() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let spaced = " lead space", broken = "line\nbreak", accented = "é ü.txt"
    for name in [spaced,"-dash","both","gone",broken,"mode","removed","type",accented] { try f.write("base\n",name) }
    try f.git("add","-A")
    try f.git("commit","-m","files")
    for name in [spaced,"-dash","both",accented] { try f.write("staged\n",name) }
    try f.write("added\n","added")
    try f.executable("mode")
    try f.git("add","--",spaced,"-dash","added","both","mode",accented)
    try f.git("rm","-q","gone")
    try f.write("unstaged\n","both")
    try f.write("unstaged\n",broken)
    try f.write("intent\n","ita")
    try f.git("add","-N","ita")
    try FileManager.default.removeItem(at:f.path.appending(path:"removed"))
    try FileManager.default.removeItem(at:f.path.appending(path:"type"))
    try FileManager.default.createSymbolicLink(atPath:f.path.appending(path:"type").path,withDestinationPath:"both")
    try f.write("loose","-loose")
    try FileManager.default.createDirectory(at:f.path.appending(path:"sub dir"),withIntermediateDirectories:false)
    try f.write("loose","sub dir/new file")

    let repo = f.repo
    let copy = try repo.workingCopy()
    #expect(copy.branch == Reference(name:"refs/heads/agent/ui",oid:try f.tip("HEAD")))
    let expected:[(String,Bool,String)] = [(spaced,true,"M"),("-dash",true,"M"),("added",true,"A"),("both",true,"M"),
        ("both",false,"M"),("gone",true,"D"),("ita",false,"A"),(broken,false,"M"),("mode",true,"M"),("removed",false,"D"),
        ("type",false,"T"),(accented,true,"M"),("-loose",false,"New"),("sub dir/new file",false,"New")]
    #expect(copy.edits == expected.map { Edit(path:$0.0,staged:$0.1,status:$0.2) })
    #expect(copy.index == (try repo.stagedEntries(copy.branch.oid)))
    #expect(copy.index.count == expected.filter { $0.1 }.count)
    #expect(!copy.conflicts && !copy.submodules)

    try f.git("add","type")
    let typed = try repo.workingCopy()
    #expect(typed.edits.contains(Edit(path:"type",staged:true,status:"T")))
    #expect(typed.index == (try repo.stagedEntries(typed.branch.oid)))
    // The tree check in commit must agree with status for every kind of staged change.
    _ = try repo.commit(typed,message:"every kind")
    #expect(try repo.workingCopy().index.isEmpty)
}

@Test func conflictsBesideStagedFiles() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.write("base","deleted")
    try f.git("add",".")
    try f.git("commit","-m","base")
    try f.git("switch","-c","other")
    try f.write("theirs","a.txt")
    try f.write("theirs","both added")
    try f.write("theirs","deleted")
    try f.git("add",".")
    try f.git("commit","-m","theirs")
    try f.git("switch","agent/ui")
    try f.write("ours","a.txt")
    try f.write("ours","both added")
    try f.git("rm","-q","deleted")
    try f.git("add",".")
    try f.git("commit","-m","ours")
    #expect(throws:GitFailure.self) { try f.git("merge","--no-edit","other") }
    try f.write("clean","A first")
    try f.write("clean","z last")
    try f.git("add","A first","z last")
    let repo = f.repo
    let copy = try repo.workingCopy()
    #expect(copy.conflicts)
    #expect(copy.edits.map(\.path) == ["A first","a.txt","both added","deleted","z last"])
    #expect(copy.edits.map(\.status) == ["A","Conflict","Conflict","Conflict","A"])
    #expect(copy.index == (try repo.stagedEntries(copy.branch.oid,conflicts:true)))
    #expect(copy.index.count == 2)
    #expect(!copy.stagedPatch.isEmpty)
}

@Test(arguments:["content","path","mode","update-ref","reset"])
func staleReviewIsRefused(_ change:String) throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("pending","b.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let preview = try repo.preview(#require(copy.edits.first { !$0.staged }),in:copy)
    switch change {
    case "content":
        try f.write("different","a.txt")
        try f.git("add","a.txt")
    case "path":
        try f.write("extra","c.txt")
        try f.git("add","c.txt")
    case "mode": try f.git("update-index","--chmod=+x","a.txt")
    case "update-ref": try f.git("update-ref","refs/heads/agent/ui",f.tip("HEAD^"))
    default: try f.git("reset","--soft","HEAD^")
    }
    let head = try f.tip("HEAD")
    let index = try f.index()
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,preview:preview) }
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"stale") }
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"stale",amend:true) }
    #expect(try f.index() == index)
    #expect(try f.tip("HEAD") == head)
    #expect(try f.leanRefs().isEmpty)
}

@Test(arguments:[false,true])
func conflictAfterReviewIsRefused(_ staged:Bool) throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("base","c.txt")
    try f.git("add","c.txt")
    try f.git("commit","-m","base")
    try f.write("stashed","c.txt")
    try f.git("stash")
    try f.write("committed","c.txt")
    try f.git("commit","-am","committed")
    if staged {
        try f.write("staged","a.txt")
        try f.git("add","a.txt")
    }
    try f.write("pending","b.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let preview = try repo.preview(#require(copy.edits.first { !$0.staged }),in:copy)
    // A conflict without MERGE_HEAD or a moved HEAD, on a file that was not part of the review.
    #expect(throws:GitFailure.self) { try f.git("stash","apply") }
    #expect(try f.tip("HEAD") == copy.branch.oid)
    #expect(try repo.ensureReady().head == copy.branch)
    // Apart from the conflict, the index is still what was reviewed.
    #expect(try repo.stagedEntries(copy.branch.oid,conflicts:true) == copy.index)
    let index = try f.index()
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,preview:preview) }
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"stale") }
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"stale",amend:true) }
    #expect(try f.index() == index)
    #expect(try f.tip("HEAD") == copy.branch.oid)
    #expect(try f.leanRefs().isEmpty)
}

@Test func dirtySubmoduleIsRefused() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.git("init","-q","-b","master","module")
    try f.write("one","module/file")
    try f.git("-C","module","add","file")
    try f.git("-C","module","commit","-qm","module")
    try f.git("add","--no-warn-embedded-repo","module")
    try f.git("commit","-qm","link")
    let repo = f.repo
    #expect(try !repo.workingCopy().submodules)
    try f.write("dirty","module/file")
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("pending","b.txt")
    let copy = try repo.workingCopy()
    #expect(copy.submodules)
    let preview = try repo.preview(#require(copy.edits.first { $0.path == "b.txt" }),in:copy)
    let index = try f.index()
    let head = try f.tip("HEAD")
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,preview:preview) }
    #expect(throws:GitFailure.self) { try repo.commit(copy,message:"blocked") }
    #expect(try f.index() == index)
    #expect(try f.tip("HEAD") == head)
}

@Test func failedHunkLeavesIndex() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write(rows(30),"a.txt")
    try f.git("commit","-am","lines")
    try f.write(rows(30,[2:"first",24:"last"]),"a.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let preview = try repo.preview(#require(copy.edits.first),in:copy)
    try f.write(preview.diff,".git/review.patch")
    // Stage something else on the second hunk's line, so that only the first hunk still applies.
    try f.write(rows(30,[24:"elsewhere"]),"a.txt")
    try f.git("add","a.txt")
    try f.write(rows(30,[2:"first",24:"last"]),"a.txt")
    let index = try f.index()
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,preview:preview,hunk:1) }
    // changeIndex relies on apply being all or nothing, so no separate check run is needed.
    #expect(throws:GitFailure.self) { try repo.action(["apply","--cached","--",f.path.appending(path:".git/review.patch").path]) }
    #expect(try f.index() == index)
}

@Test func checkoutPosition() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let repo = f.repo
    try f.write("not a revision","HEAD")
    let head = Reference(name:"refs/heads/agent/ui",oid:try f.tip("refs/heads/agent/ui"))
    #expect(try repo.headRef() == head)
    // Git reports real paths; Repository normalizes the /private prefix away.
    func normalized(_ position:Position) -> [String] { position.paths.map { Repository($0).path } }
    #expect(try normalized(repo.ensureReady(head)) == [repo.path+"/.git",repo.path+"/.git",repo.path])
    #expect(try repo.workingCopy().edits.map(\.path) == ["HEAD"])
    #expect(throws:GitFailure.self) { try repo.ensureReady(Reference(name:"refs/heads/master",oid:head.oid)) }

    try f.git("worktree","add","linked","master")
    let linked = Repository(f.path.appending(path:"linked").path)
    let position = try linked.position()
    #expect(normalized(position) == [repo.path+"/.git/worktrees/linked",repo.path+"/.git",linked.path])
    #expect(position.head.name == "refs/heads/master")

    try f.git("switch","--detach")
    #expect(try repo.ensureReady().head == Reference(name:"HEAD",oid:head.oid))
    #expect(throws:GitFailure.self) { try repo.headRef() }
    #expect(throws:GitFailure.self) { try repo.workingCopy() }

    try f.git("update-ref","refs/remotes/x/y",head.oid)
    try f.git("symbolic-ref","HEAD","refs/remotes/x/y")
    #expect(throws:GitFailure.self) { try repo.headRef() }
    #expect(throws:GitFailure.self) { try repo.workingCopy() }

    try f.git("init","-q","-b","master","unborn")
    let unborn = Repository(f.path.appending(path:"unborn").path)
    #expect(throws:GitFailure.self) { try unborn.headRef() }
    #expect(throws:GitFailure.self) { try unborn.workingCopy() }
}

private func commit(_ id:Int,_ parents:[Int] = []) -> Commit {
    Commit(id:String(id),parents:parents.map(String.init),author:"",date:.distantPast,subject:"")
}

private func parentsBelowChildren(_ commits:[Commit]) -> Bool {
    var seen = Set<String>()
    return commits.allSatisfy { commit in
        seen.insert(commit.id)
        return commit.parents.allSatisfy { !seen.contains($0) }
    }
}

@Test func childrenFirstKeepsOrderedInput() throws {
    let merge = [commit(5,[4,3]),commit(4,[2]),commit(3,[2]),commit(2,[1]),commit(1,[0])]
    #expect(try Commit.childrenFirst(merge) == merge)
    #expect(try Commit.childrenFirst([]) == [])
    // Both children move above the parent, in their original order, and unrelated rows stay put.
    let skewed = [commit(9),commit(1),commit(2,[1]),commit(3,[1]),commit(8)]
    #expect(try Commit.childrenFirst(skewed).map(\.id) == ["9","2","3","1","8"])
}

@Test func childrenFirstHandlesLongChains() throws {
    let chain = (0..<20000).map { commit($0,$0 == 0 ? [] : [$0-1]) }
    #expect(try Commit.childrenFirst(chain) == chain.reversed())
}

@Test func skewedHistoryKeepsChildrenFirst() throws {
    var f = try Fixture()
    defer { try? f.remove() }
    try f.commit("parent",at:2_000_000_000)
    try f.git("branch","side")
    try f.commit("new child",at:2_100_000_000)
    try f.git("switch","side")
    try f.commit("skewed child",at:1_000_000_000)
    let repo = f.repo
    let byDate = try repo.history(tips:["--branches"],count:300,topological:false)
    #expect(!parentsBelowChildren(byDate))
    let commits = try repo.snapshot().commits
    #expect(parentsBelowChildren(commits))
    #expect(Set(commits) == Set(byDate))
}

@Test func largerHistoryKeepsEarlierRows() throws {
    var f = try Fixture()
    defer { try? f.remove() }
    try f.commit("one",at:2_000_000_000)
    try f.git("branch","side")
    try f.commit("two",at:2_000_000_001)
    try f.git("switch","side")
    try f.commit("three",at:2_000_000_002)
    try f.commit("four",at:2_000_000_003)
    let short = try f.repo.snapshot(count:3).commits
    let long = try f.repo.snapshot(count:5).commits
    #expect(short.count == 3 && long.count == 5)
    #expect(Array(long.prefix(3)) == short)
}
