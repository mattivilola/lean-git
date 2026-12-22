import Foundation
import Testing
@testable import GitCore

@Test func chooseSeparateConflictsWithoutLosingEdits() throws {
    let a = "<<<<<<< HEAD\r\nours\r\n||||||| ancestor\r\nbase\r\n=======\r\ntheirs\r\n>>>>>>> tip\r\n"
    let b = "<<<<<<< ours\n=======\nnew\n>>>>>>> other"
    let prefix = "🇫🇮 e\u{301}\r\n"
    let manual = "hand edit 🥑\n"
    let text = prefix + a + manual + b
    let blocks = try #require(ConflictBlock.parse(text))
    try #require(blocks.count == 2)
    #expect(blocks[0].ancestor == "base\r\n")
    #expect(blocks[1].current.isEmpty)
    #expect(blocks[1].ancestor == nil)
    let edit = (text as NSString).replacingCharacters(in:blocks[1].range,with:blocks[1].replacement(.incoming))
    let first = try #require(ConflictBlock.parse(edit)?.first)
    let result = (edit as NSString).replacingCharacters(in:first.range,with:first.replacement(.both))
    #expect(result.utf8.elementsEqual((prefix+"ours\r\ntheirs\r\n"+manual+"new\n").utf8))
    #expect(ConflictBlock.parse(result)?.isEmpty == true)
}

@Test(arguments:["<<<<<<< a\nmissing","=======\n",">>>>>>> b\n","<<<<<<< a\n<<<<<<< b\n=======\n>>>>>>> end\n",
                 "<<<<<<< a\n========\n>>>>>>> b\n","<<<<<<< a\n=======\n=======\n>>>>>>> b\n",
                 "<<<<<<< a\n||||||| base\n||||||| again\n=======\n>>>>>>> end\n"])
func refuseAmbiguousBlocks(_ bad:String) {
    #expect(ConflictBlock.parse("<<<<<<< a\nok\n=======\n>>>>>>> b\n"+bad) == nil)
}

@Test func resolveRealDiff3BlocksAndStageExplicitly() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("config","merge.conflictStyle","diff3")
    try f.write(rows(35),"a.txt")
    try f.git("commit","-am","shared")
    try f.git("branch","topic")
    try f.write(rows(35,[2:"left A",28:"left B"]),"a.txt")
    try f.git("commit","-am","left")
    try f.git("switch","topic")
    try f.write(rows(35,[2:"right A",28:"right B"]),"a.txt")
    try f.git("commit","-am","right")
    #expect(throws: GitFailure.self) { try f.git("merge","agent/ui") }
    let file = try f.repo.conflict("a.txt",state:f.repo.progress())
    let blocks = try #require(ConflictBlock.parse(file.working))
    try #require(blocks.count == 2)
    let one = (file.working as NSString).replacingCharacters(in:blocks[0].range,with:blocks[0].replacement(.current))
    #expect(throws: GitFailure.self) { try f.repo.resolve(file,result:one) }
    let last = try #require(ConflictBlock.parse(one)?.first)
    let result = (one as NSString).replacingCharacters(in:last.range,with:last.replacement(.incoming))
    #expect(try String(contentsOf:f.path.appending(path:"a.txt"),encoding:.utf8) == file.working)
    try f.repo.resolve(file,result:result)
    #expect(try f.git("show",":a.txt") == Data(rows(35,[2:"right A",28:"left B"]).utf8))
    #expect(try f.repo.progress().files.isEmpty)
}
