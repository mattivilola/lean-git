import Testing
@testable import GitCore

@Test func incomingIsPinnedAndExcludesDestinationOnlyWork() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.write("agent","feature")
    try f.git("add","feature")
    try f.git("commit","-m","First")
    try f.git("commit","--allow-empty","-m","Second")
    try f.git("update-ref","refs/remotes/origin/agent/ui","HEAD")
    try f.git("switch","master")
    try f.write("destination","a.txt")
    try f.git("commit","-am","Destination only")
    try f.write("leave me alone","a.txt")
    let index = try f.index()
    let snap = try f.repo.snapshot()
    let source = try #require(snap.branch(named:"refs/remotes/origin/agent/ui"))
    let target = try #require(snap.reviewTarget(for:source,remembered:"refs/heads/gone"))
    #expect(target.short == "master")
    #expect(snap.reviewTarget(for:source,remembered:"refs/heads/agent/ui")?.local == true)
    #expect(snap.reviewTarget(for:target,remembered:nil) == nil)
    let (review,calls) = try traced { try f.repo.compare(source,into:target) }
    #expect(review.incoming.map(\.subject) == ["Second","First"])
    #expect(review.count == 2)
    #expect(review.files.map(\.path) == ["feature"])
    #expect(calls.count == 5)
    #expect(try f.index() == index)
    #expect(try String(contentsOf:f.path.appending(path:"a.txt"),encoding:.utf8) == "leave me alone")
    try f.git("commit","-am","Destination moved")
    #expect(throws: GitFailure.self) { try f.repo.compare(source,into:target) }
    #expect(try review.outdated(in:f.repo.refs()))
}

@Test func alreadyIncludedHasAnEmptyReview() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.git("commit","--allow-empty","-m","Agent only")
    let snap = try f.repo.snapshot()
    let source = try #require(snap.branch(named:"refs/heads/master"))
    let target = try #require(snap.reviewTarget(for:source,remembered:nil))
    let review = try f.repo.compare(source,into:target)
    #expect(review.count == 0 && review.incoming.isEmpty && review.files.isEmpty)
}

@Test func unchangedWorkspaceReusesGraph() async throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let repo = f.repo
    let snapshot = try await repo.workspace(count:300).0
    let trace = ProcessTrace()
    let cached = try await Repository.$trace.withValue(trace) {
        try await repo.workspace(count:300,cached:snapshot).0
    }
    #expect(cached.generation == snapshot.generation)
    #expect(!trace.commands.contains { $0.contains("log") })
    try f.git("commit","--allow-empty","-m","New tip")
    let next = try await repo.workspace(count:300,cached:cached).0
    #expect(next.generation != cached.generation)
}
