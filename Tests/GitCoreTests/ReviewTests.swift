import Foundation
import Testing
@testable import GitCore

struct Fixture {
    let path: URL
    var environment = [String:String]()
    var repo: Repository { Repository(path.path) }
    init() throws {
        path = FileManager.default.temporaryDirectory.appendingPathComponent("LeanGit-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        try git("init","-b","master")
        try write("base", "a.txt")
        try git("add",".")
        try git("commit","-m","Initial")
        try git("switch","-c","agent/ui")
    }
    func write(_ value:String,_ file:String) throws { try Data(value.utf8).write(to:path.appendingPathComponent(file)) }
    @discardableResult func git(_ args:String...) throws -> Data {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/git")
        p.arguments = ["-C",path.path,"-c","user.name=Review","-c","user.email=review@example.invalid","-c","core.hooksPath=/dev/null"] + args
        p.environment = ["HOME":path.path,"GIT_CONFIG_NOSYSTEM":"1","PATH":"/usr/bin:/bin"].merging(environment) { _, value in value }
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw GitFailure("Fixture setup failed") }
        return bytes
    }
    func remove() throws { try FileManager.default.removeItem(at:path) }
}

@Test func pinnedReview() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    let file = "-odd\npath 🐞.txt"
    try f.write("agent change",file)
    try f.git("add",".")
    try f.git("commit","-m","Review work")
    try f.git("worktree","add","linked","master")
    try f.write("staged","a.txt")
    try f.git("add","a.txt")
    try f.write("unstaged","a.txt")
    try f.write("untracked","new")
    let before = try f.git("--no-optional-locks","status","--porcelain=v2","-z")
    let index = try Data(contentsOf: f.path.appendingPathComponent(".git/index"))
    let repo = f.repo
    let snapshot = try repo.snapshot()
    #expect(snapshot.trees.count == 2)
    #expect(snapshot.current.label == "agent/ui")
    #expect(snapshot.commits.count == 2)
    let src = try #require(snapshot.refs.first { $0.short == "agent/ui" })
    let dst = try #require(snapshot.refs.first { $0.short == "master" })
    let result = try repo.compare(src, into: dst)
    #expect(result.count == 1)
    #expect(result.files.map(\.path) == [file])
    #expect(try repo.patch(from:result.base,to:src.oid,path:file).contains("+agent change"))
    #expect(try repo.changes(from:nil,to:dst.oid).map(\.path) == ["a.txt"])
    #expect(try Data(contentsOf:f.path.appendingPathComponent(".git/index")) == index)
    #expect(try f.git("--no-optional-locks","status","--porcelain=v2","-z") == before)
    #expect(try repo.worktrees() == snapshot.trees)
    try f.git("commit","-m","More agent work")
    #expect(try result.outdated(in:repo.refs()))
    #expect(throws: GitFailure.self) { try repo.compare(src, into:dst) }
    #expect(throws: GitFailure.self) { try repo.changes(from:nil,to:"--help") }
}

@Test func graphAndParse() throws {
    let commits = try Commit.parse(Data("m\0a b c\0Test\00\0Merge\0a\0r\0Test\00\0A\0b\0r\0Test\00\0B\0c\0r\0Test\00\0C\0r\0\0Test\00\0\0".utf8))
    let lanes = Lane.layout(commits)
    #expect(lanes[0].outgoing.map(\.to) == [0,1,2])
    #expect(lanes[4].column == 0)
    #expect(lanes[4].outgoing.isEmpty)
    #expect(throws: GitFailure.self) { try Commit.parse(Data("truncated".utf8)) }
    #expect(throws: GitFailure.self) { try Change.parse(Data("M\0".utf8)) }
}

extension Fixture {
    func setupRemote() throws {
        for (k,v) in [("user.name","Review"),("user.email","review@example.invalid"),("commit.gpgSign","false"),
                      ("core.hooksPath",path.appendingPathComponent(".git/hooks").path)] {
            try git("config",k,v)
        }
        try git("init","--bare","-b","master",".git/remote.git")
        try git("remote","add","origin",path.appendingPathComponent(".git/remote.git").path)
        try git("push","--set-upstream","origin","master")
        try write("reviewed","a.txt")
        try git("commit","-am","Reviewed")
    }
    func plan(progress:MergeProgress? = nil) throws -> MergePlan {
        let refs = try repo.refs()
        return try repo.prepareMerge(#require(refs.first { $0.short == "agent/ui" }),into:#require(refs.first { $0.short == "master" }),progress:progress)
    }
    func tip(_ ref:String) throws -> String {
        String(decoding:try git("rev-parse",ref),as:UTF8.self).trimmingCharacters(in:.newlines)
    }
    func dirty() throws {
        try write("staged","a.txt")
        try git("add","a.txt")
        try write("unstaged","a.txt")
        try write("pending","-new file")
    }
    func state() throws -> [Data] {
        try [git("ls-files","--stage","-z"),git("diff","--cached"),git("diff"),git("status","--porcelain","-z"),
             Data(contentsOf:path.appendingPathComponent("-new file"))]
    }
}

@Test func isolatedDelivery() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.dirty()
    let state = try f.state()
    let preview = MergeProgress(previewing:"master")
    let plan = try f.plan(progress:preview)
    #expect(preview.snapshot().timings.map(\.step) == [.compare,.fetch,.preview,.confirmPreview])
    let progress = MergeProgress(plan)
    _ = try f.repo.integrate(plan,progress:progress)
    progress.finish()
    let receipt = progress.snapshot()
    #expect(receipt.timings.map(\.step) == [.recheck,.checkout,.merge,.validate,.checkRemote,.push,.verifyRemote,.cleanup])
    #expect(receipt.finished && receipt.number == 8 && receipt.total == 8)
    #expect(receipt.timings.map(\.duration).reduce(.zero,+) == receipt.elapsed)
    #expect(try f.tip("master^1") == plan.target.oid)
    #expect(try f.tip("master^2") == plan.source.oid)
    #expect(try f.tip("HEAD") == plan.source.oid)
    #expect(try f.tip("origin/master") == f.tip("master"))
    #expect(try f.state() == state)
    #expect(try f.repo.worktrees().count == 1)
    #expect(try f.repo.pendingIntegration() == nil)
    #expect(throws: GitFailure.self) { try f.plan() }
}

@Test func rejectStaleAndBusy() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let plan = try f.plan()
    try f.git("commit","--allow-empty","-m","external change")
    #expect(throws: GitFailure.self) { try f.repo.integrate(plan) }
    try f.git("worktree","add","linked","master")
    #expect(throws: GitFailure.self) { try f.plan() }
    #expect(try f.tip("master") == plan.target.oid)
    #expect(try f.tip("origin/master") == plan.target.oid)
}

@Test func rejectThenRetryPush() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let plan = try f.plan()
    let hook = ".git/remote.git/hooks/pre-receive"
    try f.write("#!/bin/sh\nexit 1\n",hook)
    try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:f.path.appendingPathComponent(hook).path)
    let progress = MergeProgress(plan)
    #expect(throws: GitFailure.self) { try f.repo.integrate(plan,progress:progress) }
    #expect(progress.snapshot().step == .verifyRemote)
    #expect(!progress.snapshot().timings.contains { $0.step == .cleanup })
    let merged = try f.tip("master")
    #expect(try f.repo.pendingIntegration()?.commit == merged)
    #expect(try f.tip("origin/master") == plan.target.oid)
    try f.write("#!/bin/sh\nexit 0\n",hook)
    let retry = MergeProgress(plan,retry:true)
    _ = try f.repo.retryPush(progress:retry)
    #expect(retry.snapshot().timings.map(\.step) == [.checkRemote,.push,.verifyRemote,.cleanup])
    #expect(try f.tip("origin/master") == merged)
    #expect(try f.tip("master") == merged)
}

@Test func savesFollowBranches() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let a = try f.repo.headRef()
    let b = Reference(name:"refs/heads/master",oid:try f.tip("master"))
    try f.dirty()
    try f.write("ignored",".git/info/exclude")
    try f.write("secret","ignored")
    let stateA = try f.state()
    let plan = try f.repo.prepareSwitch(to:b)
    _ = try f.repo.switchBranch(plan)
    #expect(try f.repo.statusBytes().isEmpty)
    #expect(try f.repo.savedBranches().count == 1)
    try f.dirty()
    try f.write("other","-new file")
    let stateB = try f.state()
    _ = try f.repo.switchBranch(f.repo.prepareSwitch(to:a))
    #expect(try f.state() == stateA)
    _ = try f.repo.switchBranch(f.repo.prepareSwitch(to:b))
    #expect(try f.state() == stateB)
    #expect(try String(contentsOf:f.path.appendingPathComponent("ignored"),encoding:.utf8) == "secret")
}

@Test func changedCheckoutStopsSwitch() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.dirty()
    let b = Reference(name:"refs/heads/master",oid:try f.tip("master"))
    let preview = try f.repo.prepareSwitch(to:b)
    try f.write("new edit","a.txt")
    #expect(throws:GitFailure.self) { try f.repo.switchBranch(preview) }
    #expect(try f.repo.savedBranches().isEmpty)
    #expect(try f.repo.headRef().short == "agent/ui")
}

@Test func currentDestinationAndConflicts() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    try f.git("switch","master")
    let plan = try f.plan()
    #expect(plan.updatesCurrent)
    let progress = MergeProgress(plan)
    _ = try f.repo.integrate(plan,progress:progress)
    #expect(progress.snapshot().timings.map(\.step) == [.recheck,.merge,.validate,.checkRemote,.push,.verifyRemote])
    #expect(progress.snapshot().total == 6)
    #expect(try f.tip("HEAD^2") == plan.source.oid)
    #expect(try f.tip("origin/master") == f.tip("HEAD"))
    try f.write("master changed","a.txt")
    try f.git("commit","-am","Destination edit")
    try f.git("push","origin","master")
    let destination = try f.tip("master")
    try f.git("switch","agent/ui")
    try f.write("source changed","a.txt")
    try f.git("commit","-am","Source edit")
    do {
        _ = try f.plan()
        Issue.record("Conflicted merge was accepted")
    } catch let failure as GitFailure {
        #expect(failure.message.contains("a.txt"))
    }
    #expect(try f.tip("master") == destination)
    #expect(try f.repo.pendingIntegration() == nil)
}

@Test func movedRemoteBlocksPublication() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let plan = try f.plan()
    try f.git("push","origin","HEAD:refs/heads/master")
    #expect(throws:GitFailure.self) { try f.repo.integrate(plan) }
    #expect(try f.tip("master") == plan.target.oid)
    #expect(try f.repo.pendingIntegration() == nil)
}

@Test func savedBranchCannotBeSilentlyReplaced() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let a = try f.repo.headRef()
    let b = Reference(name:"refs/heads/master",oid:try f.tip("master"))
    try f.dirty()
    _ = try f.repo.switchBranch(f.repo.prepareSwitch(to:b))
    try f.git("branch","-m","agent/ui","renamed")
    try f.git("branch","agent/ui",a.oid)
    #expect(throws:GitFailure.self) { try f.repo.prepareSwitch(to:a) }
    #expect(try f.repo.savedBranches().count == 1)
    #expect(try f.repo.headRef() == b)
}

@Test func recentCommitsCountSharedHistoryOnce() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupRemote()
    let head = try f.tip("HEAD")
    try f.git("tag","same-tip")
    #expect(try f.repo.recentCommits(head:head).count == 2)
    #expect(try f.repo.recentCommits(head:head,now:Date().addingTimeInterval(90000)).isEmpty)
    #expect(throws:GitFailure.self) { try f.repo.recentCommits(head:"--all") }
}

@Test func mergeClockStopsAndCoalescesRepeatedVerification() {
    let report = MergeProgress(previewing:"master")
    let start = ContinuousClock.now
    report.begin(.compare,at:start)
    report.begin(.fetch,at:start + .seconds(2))
    report.begin(.fetch,at:start + .seconds(3))
    report.finish(at:start + .seconds(67))
    report.finish(at:start + .seconds(68))
    report.begin(.preview,at:start + .seconds(69))
    let state = report.snapshot()
    #expect(state.step == .fetch && state.number == 2 && state.total == 4)
    #expect(state.elapsed == .seconds(67))
    #expect(state.stepElapsed == .seconds(65))
    #expect(state.timings.count == 2)
}
