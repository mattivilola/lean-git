import Testing
@testable import GitCore

@Test func sideBySideKeepsContextAndGaps() throws {
    let rows = try #require(ConflictLine.align("a\r\nb\r\nc\r\nold\r\n", "a\r\nextra\r\nb\r\nc\r\nnew\r\n"))
    #expect(rows.map(\.left) == ["a",nil,"b","c","old"])
    #expect(rows.map(\.right) == ["a","extra","b","c","new"])
    #expect(rows.map(\.changed) == [false,true,false,false,true])
    #expect(ConflictLine.align("","line\n")?.first?.left == nil)
    #expect(ConflictLine.align("é\n","e\u{301}\n")?.first?.changed == true)
}

@Test func largeConflictPreviewIsBounded() throws {
    #expect(ConflictLine.align(String(repeating:"x",count:300000),"y") == nil)
    #expect(ConflictLine.align(String(repeating:"\n",count:4100),"") == nil)
    let rows = try #require(ConflictLine.align(String(repeating:"x\n",count:500),"y\n"))
    #expect(rows.count == 500 && rows.last?.right == nil)
}
