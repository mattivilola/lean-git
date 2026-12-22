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
