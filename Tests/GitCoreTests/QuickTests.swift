import Foundation
import Testing
@testable import GitCore

private func numbered(_ patch:Patch) -> [String] {
    patch.numbers.map { "\($0.old.map(String.init) ?? "-"):\($0.new.map(String.init) ?? "-")" }
}

@Test func patchNumbering() {
    let patch = Patch("""
    diff --git a/x b/x
    --- a/x
    +++ b/x
    @@ -3,3 +3,3 @@ context
     same
    --- removed dashes
    +++ added pluses

    @@ -10 +10,2 @@
    -old
    \\ No newline at end of file
    +new
    +more
    diff --git a/y b/y
    --- a/y
    +++ b/y

    """)
    #expect(numbered(patch) == ["-:-","-:-","-:-","-:-","3:3","4:-","-:4","5:5","-:-","10:-","-:-","-:10","-:11",
                                "-:-","-:-","-:-","-:-"])
    #expect(patch.firstHunk == 3)
    #expect(patch.count == patch.numbers.count)
}

@Test func patchNormalizationAndOddInput() {
    let long = String(repeating:"x",count:9000)
    let patch = Patch("@@ -0,0 +1,2 @@\r\n+one\r\n+"+long+"\r\n")
    #expect(patch.lines[1] == "+one")
    #expect(patch.lines[2] == "+"+String(repeating:"x",count:8191)+" … [line clipped]")
    #expect(numbered(patch) == ["-:-","-:1","-:2","-:-"])
    #expect(numbered(Patch("@@ -1,2 +0,0 @@\n-a\n-b\n")) == ["-:-","1:-","2:-","-:-"])
    for header in ["@@","@@ nonsense @@","@@ -x +1 @@","@@ -1 +99999999999999999999 @@","@@ -1,2,3 +1 @@","@@ -1 +1"] {
        let odd = Patch(header+"\n+a\n-b")
        #expect(odd.numbers.allSatisfy { $0 == Patch.LineNumber() })
    }
    #expect(Patch().isEmpty)
    #expect(Patch("plain").firstHunk == 1)
}

@Test func patchLinesAgreeWithLineStaging() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.write("one\ntwo\nthree\n","a.txt")
    try f.git("commit","-am","lines")
    try f.write("one\nTWO é\u{301}\nthree\nfour\n","a.txt")
    let repo = f.repo
    let copy = try repo.workingCopy()
    let preview = try repo.preview(#require(copy.edits.first),in:copy)
    #expect(preview.allowsLines)
    #expect(preview.hunks.count == 1)
    #expect(preview.patch.lines == preview.diff.components(separatedBy:"\n"))
    let added = try #require(preview.patch.lines.firstIndex(of:"+four"))
    #expect(preview.patch.numbers[added] == Patch.LineNumber(new:4))
    try repo.changeIndex(copy,preview:preview,line:added)
    let staged = try repo.workingCopy().stagedPatch
    #expect(staged.contains("+four"))
    #expect(!staged.contains("+TWO"))
}

@Test func historySearch() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.write("next","a.txt")
    try f.git("commit","-am","Polish Ärger","--author=Zed Person <zed@example.invalid>")
    let snapshot = try f.repo.snapshot()
    #expect(try snapshot.search("") == [0,1])
    #expect(try snapshot.search("ärger") == [0])
    #expect(try snapshot.search("zed") == [0])
    #expect(try snapshot.search("INITIAL") == [1])
    #expect(try snapshot.search(String(snapshot.commits[1].id.prefix(10))) == [1])
    #expect(try snapshot.search("absent").isEmpty)
}

@Test func branchFiltering() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("branch","feature/app/dialog")
    try f.git("tag","v1-dialog")
    try f.git("tag","other")
    let snapshot = try f.repo.snapshot()
    let found = try snapshot.filterBranches("DIALOG")
    #expect(found.query == "DIALOG")
    #expect(found.locals.map(\.title) == ["feature","app","dialog"])
    #expect(found.remotes.isEmpty)
    #expect(found.tags.map(\.short) == ["v1-dialog"])
    #expect(try snapshot.filterBranches("").tags.count == 2)
}

@MainActor @Test func reviewCache() {
    let cache = ReviewCache()
    let one = Repository("/tmp/one"), two = Repository("/tmp/two")
    let files = [Change(status:"M",path:"a")]
    cache.store(files:files,one,nil,"after")
    cache.store(patch:Patch("+a"),one,"before","after","a")
    #expect(cache.files(one,nil,"after") == files)
    #expect(cache.patch(one,"before","after","a")?.lines == ["+a"])
    #expect(cache.files(two,nil,"after") == nil)
    #expect(cache.files(one,"before","after") == nil)
    #expect(cache.patch(two,"before","after","a") == nil)
    #expect(cache.patch(one,"before","other","a") == nil)
    #expect(cache.patch(one,"before","after","b") == nil)
    cache.store(patch:Patch(String(repeating:String(repeating:"x",count:8000)+"\n",count:200)),one,"before","after","big")
    #expect(cache.patch(one,"before","after","big") == nil)
    cache.removeAll()
    #expect(cache.files(one,nil,"after") == nil)
    #expect(cache.patch(one,"before","after","a") == nil)
}

@MainActor @Test func patchCacheAccountsForLineStorage() {
    let patch = Patch("a\r\n🌱\n"+String(repeating:"\n",count:40_000))
    #expect(patch.maxLineBytes == 4)
    #expect(patch.cacheCost > 1 << 20)
    let cache = ReviewCache(), repo = Repository("/tmp/line-storage")
    cache.store(patch:patch,repo,nil,"tip","lines")
    #expect(cache.patch(repo,nil,"tip","lines") == nil)
    #expect(Patch(String(repeating:"a",count:9000)).maxLineBytes == 8192+" … [line clipped]".utf8.count)
}
