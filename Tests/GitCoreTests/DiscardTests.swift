import Foundation
import Testing
@testable import GitCore

@Test func discardHunkThenFilePreservesIndexAndRecoveryCopies() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let repo = f.repo
    let folder = try repo.discardedFiles()
    defer { try? FileManager.default.removeItem(at:folder) }
    let staged = rows(50,[2:"staged"])
    let original = rows(50,[2:"staged",13:"first",40:"last"])
    let partial = rows(50,[2:"staged",13:"first"])
    try f.write(staged,"a.txt")
    try f.git("add","a.txt")
    try f.write(original,"a.txt")
    try f.write("leave","other")
    let index = try f.entries()
    let copy = try repo.workingCopy()
    let edit = try #require(copy.edits.first { !$0.staged && $0.path == "a.txt" })
    let preview = try repo.preview(edit,in:copy)
    #expect(preview.canDiscard && preview.hunks.count == 2)
    let mid = try repo.discard(copy,preview:preview,hunk:1)
    #expect(try Data(contentsOf:f.url("a.txt")) == Data(partial.utf8))
    #expect(try f.entries() == index)
    let done = try repo.discard(mid,preview:repo.preview(edit,in:mid))
    #expect(try Data(contentsOf:f.url("a.txt")) == Data(staged.utf8))
    #expect(try f.entries() == index)
    #expect(done.edits.filter { !$0.staged }.map(\.path) == ["other"])
    let saves = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
    let contents = try saves.map { try Data(contentsOf:$0.appending(path:"a.txt")) }
    #expect(Set(contents) == [Data(original.utf8),Data(partial.utf8)])
}

@Test func discardRefusesStagedStaleAndInvalidSelections() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.dirty()
    let repo = f.repo
    let copy = try repo.workingCopy()
    let staged = try repo.preview(#require(copy.edits.first { $0.staged }),in:copy)
    let preview = try repo.preview(#require(copy.edits.first { !$0.staged && $0.path == "a.txt" }),in:copy)
    #expect(!staged.canDiscard)
    #expect(throws:GitFailure.self) { try repo.discard(copy,preview:staged) }
    #expect(throws:GitFailure.self) { try repo.discard(copy,preview:preview,hunk:42) }
    try f.write("changed externally","a.txt")
    let before = try f.state()
    #expect(throws:GitFailure.self) { try repo.discard(copy,preview:preview) }
    #expect(try f.state() == before)
    let changed = try repo.preview(preview.edit,in:copy)
    try f.git("add","--","-new file")
    let moved = try f.state()
    #expect(throws:GitFailure.self) { try repo.discard(copy,preview:changed) }
    #expect(try f.state() == moved)
    #expect(try !FileManager.default.fileExists(atPath:repo.discardedFiles().path))
}

@Test func discardNewAndRestoreDeletedLiteralPaths() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let repo = f.repo
    let folder = try repo.discardedFiles()
    defer { try? FileManager.default.removeItem(at:folder) }
    let name = ":(glob)*"
    try f.write("keep this",name)
    try f.delete("a.txt")
    let copy = try repo.workingCopy()
    let new = try repo.preview(#require(copy.edits.first { $0.path == name }),in:copy)
    let mid = try repo.discard(copy,preview:new)
    #expect(!FileManager.default.fileExists(atPath:f.url(name).path))
    let saves = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
    let backup = try #require(saves.first)
    #expect(try Data(contentsOf:backup.appending(path:name)) == Data("keep this".utf8))
    let deleted = try repo.preview(#require(mid.edits.first),in:mid)
    #expect(try repo.discard(mid,preview:deleted).edits.isEmpty)
    #expect(try Data(contentsOf:f.url("a.txt")) == Data("base".utf8))
}
