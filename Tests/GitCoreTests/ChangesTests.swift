import Foundation
import Testing
@testable import GitCore

extension Fixture {
    func url(_ file:String) -> URL { path.appending(path:file) }
    func delete(_ file:String) throws { try FileManager.default.removeItem(at:url(file)) }
    func link(_ file:String,to target:String) throws {
        try FileManager.default.createSymbolicLink(atPath:path.path+"/"+file,withDestinationPath:target)
    }
    func entries() throws -> Data { try git("ls-files","--stage","-z") }
    // What Git itself would leave in the index, worked out in a scratch copy of it.
    func expected(_ command:String...) throws -> Data {
        let scratch = url(".git/expected-index")
        try? FileManager.default.removeItem(at:scratch)
        try FileManager.default.copyItem(at:url(".git/index"),to:scratch)
        var other = self
        other.environment = ["GIT_INDEX_FILE":scratch.path]
        for step in command { try other.git(step,step == "add" ? "-A" : "-q") }
        return try other.entries()
    }
    // A commit on a branch that is not checked out.
    func advance(_ ref:String,from parent:String? = nil) throws {
        let id = String(decoding:try git("commit-tree",tip(ref+"^{tree}"),"-p",tip(parent ?? ref),"-m",UUID().uuidString),as:UTF8.self)
        try git("update-ref",ref,id.trimmingCharacters(in:.newlines))
    }
}

private func failure(_ body:() throws -> Void) -> String? {
    do { try body() } catch { return (error as? GitFailure)?.message ?? "\(error)" }
    return nil
}

private let odd = ["-dash",":colon",":(glob)x"," lead space","trail space ","line\nbreak","quo\"te'","*","st*r",
                   "[a]","back\\slash","é ü.txt","日本"]

@Test func hunkRowsMatchHunks() throws {
    let text = Patch("@@ -1,3 +1,3 @@\n @@ context\n-@@ -1 +1 @@\n+++ b/x\n--- a/x\n+@@ \n@@ -9 +9 @@\n-a\n+b\n")
    #expect(text.hunkRows == [0,6])
    #expect(text.firstHunk == 0)
    #expect(Patch().hunkRows.isEmpty && Patch("plain").hunkRows.isEmpty)

    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write(rows(40,[1:"-- a/x",2:"@@ -1 +1 @@",30:"++ b/x"]),"a.txt")
    try f.git("commit","-am","lines")
    try f.write(rows(40,[1:"++ b/x",2:"@@ changed @@",15:"@@ ",30:"-- a/x"]),"a.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let preview = try repo.preview(#require(copy.edits.first),in:copy)
    #expect(preview.hunks.count == 3)
    #expect(preview.patch.hunkRows.count == preview.hunks.count)
    #expect(preview.patch.hunkRows.map { preview.patch.lines[$0] } == preview.hunks)
    #expect(preview.patch.firstHunk == preview.patch.hunkRows.first)
}

@Test func batchStagesEveryKind() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let tracked = odd + ["star","x","both","gone","mode","type","link","rename me"]
    for name in tracked where name != "link" { try f.write("base \(name)\n",name) }
    try f.link("link",to:"star")
    try f.git("add","-A")
    try f.git("commit","-m","files")
    for name in odd + ["star","x"] { try f.write("changed\n",name) }
    try f.write("staged\n","both")
    try f.git("add","both")
    try f.write("unstaged\n","both")
    try f.delete("gone")
    try f.executable("mode")
    try f.delete("type")
    try f.link("type",to:"star")
    try f.delete("link")
    try f.link("link",to:"both")
    try f.delete("rename me")
    try f.write("base rename me\n","renamed")
    for name in odd { try f.write("new\n","new "+name); try f.write("first\n",name+".new") }
    try f.link("new link",to:"missing target")
    try f.write("intent\n","intent")
    try f.git("add","-N","intent")

    let repo = f.repo
    var copy = try repo.workingCopy()
    let all = copy.edits.filter { !$0.staged }
    #expect(Set(all.map(\.status)) == ["M","D","T","A","New"])
    let expected = try f.expected("add")
    var (result,calls) = try traced { try repo.changeIndex(copy,edits:all) }
    #expect(calls.count <= 9,"\(calls)")
    #expect(try f.entries() == expected)
    var fresh = try repo.workingCopy()
    #expect(result.branch == fresh.branch && result.edits == fresh.edits && result.index == fresh.index)
    #expect(result.stagedPatch == fresh.stagedPatch && result.stagedPatchComplete)
    #expect(result.edits.allSatisfy { $0.staged })
    #expect(result.files == result.edits.count)

    copy = result
    let reset = try f.expected("reset")
    (result,calls) = try traced { try repo.changeIndex(copy,edits:copy.edits) }
    #expect(calls.count <= 8,"\(calls)")
    #expect(try f.entries() == reset)
    fresh = try repo.workingCopy()
    #expect(result.edits == fresh.edits && result.index == fresh.index && result.index.isEmpty)
    #expect(result.stagedPatch.isEmpty)
}

@Test func batchSubsetLeavesTheRest() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let names = odd + ["star","a","x","both"]
    for name in names { try f.write("base\n",name) }
    try f.git("add","-A")
    try f.git("commit","-m","files")
    try f.write("staged\n","both")
    try f.git("add","both")
    for name in names { try f.write("changed\n",name) }
    // "*" and "st*r" must name only themselves.
    for name in ["new *","new star"] { try f.write("new\n",name) }

    let repo = f.repo
    let copy = try repo.workingCopy()
    let chosen = ["*","st*r","[a]",":colon","-dash","line\nbreak","both","new *"]
    let picked = copy.edits.filter { !$0.staged && chosen.contains($0.path) }
    #expect(picked.count == chosen.count)
    var (result,calls) = try traced { try repo.changeIndex(copy,edits:picked) }
    #expect(calls.count <= 9,"\(calls)")
    #expect(result.edits.filter { !$0.staged } == copy.edits.filter { !$0.staged && !chosen.contains($0.path) })
    #expect(Set(result.edits.filter(\.staged).map(\.path)) == Set(chosen))
    // The partly staged file is now staged whole.
    #expect(try f.git("show",":both") == Data("changed\n".utf8))
    #expect(try repo.workingCopy().edits == result.edits)

    let before = result
    let back = before.edits.filter { $0.staged && $0.path != "st*r" && $0.path != "new *" }
    (result,calls) = try traced { try repo.changeIndex(before,edits:back) }
    #expect(calls.count <= 8,"\(calls)")
    #expect(result.edits.filter(\.staged).map(\.path) == ["new *","st*r"])
    #expect(try repo.workingCopy().edits == result.edits)

    // One kind of unstaged edit needs one write.
    let modified = result.edits.filter { !$0.staged && $0.status == "M" }
    (_,calls) = try traced { try repo.changeIndex(result,edits:modified) }
    #expect(calls.count <= 8,"\(calls)")
}

@Test(arguments:["content","path","head","reset"])
func staleBatchIsRefused(_ change:String) throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("pending","b.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    switch change {
    case "content":
        try f.write("different","a.txt")
        try f.git("add","a.txt")
    case "path":
        try f.write("extra","c.txt")
        try f.git("add","c.txt")
    case "head": try f.git("update-ref","refs/heads/agent/ui",f.tip("HEAD^"))
    default: try f.git("reset","--soft","HEAD^")
    }
    let index = try f.index()
    for staged in [false,true] {
        #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:copy.edits.filter { $0.staged == staged }) }
    }
    #expect(try f.index() == index)
}

@Test func invalidBatchIsRefused() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("unstaged","a.txt")
    try f.write("pending","b.txt")
    try f.write("pending","c.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let index = try f.index()
    let unstaged = copy.edits.filter { !$0.staged }
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:[]) }
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:copy.edits) }
    for edit in [Edit(path:"absent",staged:false,status:"New"),Edit(path:"b.txt",staged:false,status:"M"),
                 Edit(path:"b.txt",staged:true,status:"New")] {
        #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:[edit]) }
    }
    // A New path that is gone, or now a directory, stops the tracked edit beside it too.
    try f.delete("b.txt")
    #expect(failure { _ = try repo.changeIndex(copy,edits:unstaged) } == "File changed. Reload and review it again.")
    try FileManager.default.createDirectory(at:f.url("b.txt"),withIntermediateDirectories:false)
    try f.write("surprise","b.txt/inside")
    #expect(failure { _ = try repo.changeIndex(copy,edits:unstaged) } == "File changed. Reload and review it again.")
    #expect(try f.index() == index)
}

@Test func conflictedBatchIsRefused() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.git("switch","-c","other","master")
    try f.write("theirs","a.txt")
    try f.git("commit","-am","theirs")
    try f.git("switch","agent/ui")
    #expect(throws:GitFailure.self) { try f.git("merge","--no-edit","other") }
    try f.write("loose","loose")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let index = try f.index()
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:copy.edits) }
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:copy.edits.filter { $0.path == "loose" }) }
    #expect(try f.index() == index)
    let overview = try repo.overview()
    #expect(overview.conflicts && overview.files == 2)
}

@Test func dirtySubmoduleStopsBatch() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.git("init","-q","-b","master","module")
    try f.write("one","module/file")
    try f.git("-C","module","add","file")
    try f.git("-C","module","commit","-qm","module")
    try f.git("add","--no-warn-embedded-repo","module")
    try f.git("commit","-qm","link")
    try f.write("dirty","module/file")
    try f.write("pending","b.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let index = try f.index()
    #expect(throws:GitFailure.self) { try repo.changeIndex(copy,edits:copy.edits.filter { $0.path == "b.txt" }) }
    #expect(try f.index() == index)
}

private func working(_ edits:[Edit]) -> WorkingCopy {
    WorkingCopy(branch:Reference(name:"refs/heads/main",oid:"abc"),edits:edits,stagedPatch:"",stagedPatchComplete:true,
                index:[],submodules:false)
}

@Test func selectionFollowsStaging() {
    func edit(_ path:String,_ staged:Bool = false,_ status:String = "M") -> Edit { Edit(path:path,staged:staged,status:status) }
    let old = working([edit("a"),edit("b",true),edit("b"),edit("c"),edit("d"),edit("e")])
    let (a,b,c,d,e) = (old.edits[0],old.edits[2],old.edits[3],old.edits[4],old.edits[5])
    // Partly staged: the file stays, as the fresh copy has it.
    #expect(working([edit("a"),edit("b"),edit("c",false,"T")]).following([c],in:old) == edit("c",false,"T"))
    #expect(working([a,b,d,e]).following([c],in:old) == d)
    #expect(working([a,b,c,d]).following([e],in:old) == d)
    // The next one has gone too, and the staged side never counts.
    #expect(working([edit("b",true),a,e]).following([c],in:old) == e)
    #expect(working([a,d]).following([b,c],in:old) == d)
    #expect(working([a,edit("b",true)]).following([c,d,e],in:old) == a)
    #expect(working([a,c,e]).following([d,b],in:old) == e)
    // After the last handled file comes first, even with a gap before it.
    #expect(working([c,e]).following([b,d],in:old) == e)
    // Several handled: a file that survived is not preferred over what follows.
    #expect(working([b,d]).following([b,c],in:old) == d)
    #expect(working([edit("b",true)]).following([a,b,c,d,e],in:old) == nil)
    #expect(working([a]).following([],in:old) == nil)
}

@Test func distinctFilesByBytes() {
    let copy = working([Edit(path:"a",staged:true,status:"M"),Edit(path:"a",staged:false,status:"M"),
                        Edit(path:"\u{e9}",staged:false,status:"New"),Edit(path:"e\u{301}",staged:false,status:"New")])
    #expect(copy.files == 3)
    #expect(working([]).files == 0)
}

@Test func sameIndexIgnoresTheWorktree() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    let repo = f.repo
    var copy = try repo.workingCopy()
    try f.write("unstaged","a.txt")
    try f.write("loose","loose")
    #expect(try repo.workingCopy().sameIndex(as:copy))
    try f.git("add","a.txt")
    #expect(try !repo.workingCopy().sameIndex(as:copy))
    copy = try repo.workingCopy()
    try f.git("add","loose")
    #expect(try !repo.workingCopy().sameIndex(as:copy))
    copy = try repo.workingCopy()
    try f.advance("refs/heads/agent/ui")
    #expect(try !repo.workingCopy().sameIndex(as:copy))
    copy = try repo.workingCopy()
    try f.git("branch","-m","renamed")
    #expect(try !repo.workingCopy().sameIndex(as:copy))
}

@Test func unchangedCopiesAreEqual() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("loose","loose")
    let repo = f.repo
    var copy = try repo.workingCopy()
    // Nothing new must redraw nothing, even after the index file was rewritten.
    try f.git("update-index","--refresh")
    #expect(try repo.workingCopy() == copy)
    // A worktree edit that only changes what a preview shows leaves the copy equal.
    let preview = try repo.preview(#require(copy.edits.first { !$0.staged }),in:copy)
    try f.write("changed","loose")
    #expect(try repo.workingCopy() == copy)
    #expect(try !repo.preview(preview.edit,in:copy).matches(preview))
    try f.write("unstaged","a.txt")
    #expect(try repo.workingCopy() != copy)
    copy = try repo.workingCopy()
    try f.write("restaged","a.txt")
    try f.git("add","a.txt")
    try f.write("unstaged","a.txt")
    // The same files and states, with other staged content.
    let restaged = try repo.workingCopy()
    #expect(restaged.edits == copy.edits && restaged != copy)
}

@Test func refreshPacing() {
    let start = ContinuousClock.now
    var pace = RefreshPace()
    #expect(pace.wait(at:start,active:true) == .zero && pace.wait(at:start,active:false) == .zero)
    func finish(_ duration:Duration) -> ContinuousClock.Instant {
        let end = start.advanced(by:duration)
        pace.finished(from:start,to:end)
        return end
    }
    var end = finish(.milliseconds(20))
    #expect(pace.wait(at:end,active:true) == .milliseconds(250))
    #expect(pace.wait(at:end,active:false) == .seconds(2))
    #expect(pace.wait(at:end.advanced(by:.milliseconds(100)),active:true) == .milliseconds(150))
    #expect(pace.wait(at:end.advanced(by:.seconds(3)),active:false) == .zero)
    end = finish(.milliseconds(500))
    #expect(pace.wait(at:end,active:true) == .seconds(2))
    #expect(pace.wait(at:end,active:false) == .seconds(5))
}

@Test func hugeStagedPatchCanStillBeUnstaged() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    func staged(_ length:Int) throws -> WorkingCopy {
        try f.write(String(repeating:"x",count:length),"a.txt")
        try f.git("add","a.txt")
        return try repo.workingCopy()
    }
    // One long line, so the patch grows byte for byte with the file.
    let limit = 4 << 20, probe = limit - 1000
    let exact = probe + limit - (try staged(probe)).stagedPatch.utf8.count
    let whole = try staged(exact)
    #expect(whole.stagedPatch.utf8.count == limit && whole.stagedPatchComplete)
    let copy = try staged(exact+1)
    #expect(!copy.stagedPatchComplete)
    let index = try f.index(), head = try f.tip("HEAD")
    let refusal = "The staged patch is too large to review here. Unstage files or commit in Git."
    #expect(failure { _ = try repo.commit(copy,message:"unseen") } == refusal)
    #expect(failure { _ = try repo.commit(copy,message:"unseen",amend:true) } == refusal)
    #expect(try f.index() == index)
    #expect(try f.tip("HEAD") == head)
    let result = try repo.changeIndex(copy,edits:copy.edits.filter(\.staged))
    #expect(result.stagedPatchComplete && result.stagedPatch.isEmpty)
}

@Test func upstreamTracking() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    func ref(_ name:String) throws -> Reference { Reference(name:"refs/heads/"+name,oid:try f.tip("refs/heads/"+name)) }
    func state(_ name:String) throws -> Tracking? { try repo.tracking(ref(name)) }
    func expect(_ name:String,_ ahead:Int,_ behind:Int,gone:Bool = false) -> Tracking {
        Tracking(upstream:"origin/"+name,ahead:ahead,behind:behind,gone:gone)
    }
    #expect(try state("agent/ui") == nil)
    for name in ["topic","topic2","a]b","é","x/y"] {
        try f.git("branch",name,"master")
        try f.git("push","-q","-u","origin",name)
        #expect(try state(name) == expect(name,0,0))
    }
    try f.advance("refs/heads/topic2")
    let (result,calls) = try traced { try state("topic") }
    #expect(calls.count == 1)
    #expect(result == expect("topic",0,0))
    #expect(try state("topic2") == expect("topic2",1,0))
    for name in ["topic","a]b","é"] {
        try f.advance("refs/heads/"+name)
        #expect(try state(name) == expect(name,1,0))
        try f.advance("refs/remotes/origin/"+name,from:"refs/remotes/origin/"+name)
        try f.advance("refs/remotes/origin/"+name)
        #expect(try state(name) == expect(name,1,2))
        try f.git("update-ref","refs/heads/"+name,f.tip("master"))
        #expect(try state(name) == expect(name,0,2))
        try f.git("update-ref","-d","refs/remotes/origin/"+name)
        #expect(try state(name) == expect(name,0,0,gone:true))
    }
    // "refs/heads/x" only matches the branch below it.
    #expect(throws:GitFailure.self) { try repo.tracking(Reference(name:"refs/heads/x",oid:"")) }
}

@Test func closedTabOverview() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let repo = f.repo
    #expect(try repo.overview() == Overview(files:0,conflicts:false,tracking:nil))
    try f.git("branch","--set-upstream-to=origin/master")
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("unstaged","a.txt")
    try f.write("loose","loose")
    let index = try f.index()
    let (result,calls) = try traced { try repo.overview() }
    #expect(calls.count == 1,"\(calls)")
    #expect(result == Overview(files:2,conflicts:false,tracking:Tracking(upstream:"origin/master",ahead:1,behind:0,gone:false)))
    #expect(try f.index() == index)
    try f.advance("refs/remotes/origin/master")
    #expect(try repo.overview().tracking == Tracking(upstream:"origin/master",ahead:1,behind:1,gone:false))
    try f.git("update-ref","-d","refs/remotes/origin/master")
    #expect(try repo.overview().tracking == Tracking(upstream:"origin/master",ahead:0,behind:0,gone:true))
    try f.git("switch","--detach")
    #expect(throws:GitFailure.self) { try repo.overview() }
}
