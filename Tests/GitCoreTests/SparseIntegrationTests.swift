import Foundation
import Testing
@testable import GitCore

extension Fixture {
    func setupSparse() throws {
        try setupRemote()
        try git("config","--unset","core.hooksPath")
        try git("config","extensions.worktreeConfig","true")
    }
}

@Test func sparseMergeRetryPreservesCheckoutAndUsesNoProjectFiles() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupSparse()
    try f.dirty()
    let state = try f.state()
    let config = try f.git("config","--local","--list")
    let plan = try f.plan()
    let hook = ".git/remote.git/hooks/pre-receive"
    try f.write("#!/bin/sh\nexit 1\n",hook)
    try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:f.path.appendingPathComponent(hook).path)
    let progress = MergeProgress(plan)
    #expect(throws: GitFailure.self) { try f.repo.integrate(plan,progress:progress) }
    let pending = try #require(try f.repo.pendingIntegration())
    #expect(pending.sparse == true)
    let id = try #require(pending.commit)
    #expect(progress.snapshot().timings.map(\.step) == [.recheck,.sparseCheckout,.merge,.validate,.checkRemote,.push,.verifyRemote])
    #expect(try FileManager.default.contentsOfDirectory(atPath:pending.worktree) == [".git"])
    #expect(try f.tip("master^1") == plan.target.oid)
    #expect(try f.tip("master^2") == plan.source.oid)
    #expect(try f.tip("master^{tree}") == plan.tree)
    #expect(try f.tip("origin/master") == plan.target.oid)
    try f.write("#!/bin/sh\nexit 0\n",hook)
    _ = try f.repo.retryPush()
    #expect(try f.tip("origin/master") == id)
    #expect(try f.tip("HEAD") == plan.source.oid)
    #expect(try f.state() == state)
    #expect(try f.git("config","--local","--list") == config)
    #expect(try f.repo.worktrees().count == 1)
    #expect(try f.repo.pendingIntegration() == nil)
}

@Test func newCheckoutHookRestoresFullCheckout() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupSparse()
    let plan = try f.plan()
    let marker = f.path.appendingPathComponent(".git/observed")
    let hook = ".git/hooks/post-checkout"
    try f.write("#!/bin/sh\ntest -f a.txt && echo ok > \"$(git rev-parse --git-common-dir)/observed\"\n",hook)
    try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:f.path.appendingPathComponent(hook).path)
    let progress = MergeProgress(plan)
    _ = try f.repo.integrate(plan,progress:progress)
    #expect(progress.snapshot().timings.map(\.step).contains(.checkout))
    #expect(try String(contentsOf:marker,encoding:.utf8) == "ok\n")
}

@Test func sparseMergeGuards() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupSparse()
    let common = try f.repo.directories()[1]
    let plan = try f.plan()
    #expect(try f.repo.sparseCandidate(plan.tree,common:common))
    try f.git("config","filter.example.clean","cat")
    #expect(try !f.repo.sparseCandidate(plan.tree,common:common))
    try f.git("config","--unset","filter.example.clean")
    try f.write("*.txt text\n",".gitattributes")
    try f.git("add",".gitattributes")
    try f.git("commit","-m","Change attributes")
    #expect(try !f.repo.sparseCandidate(f.tip("HEAD^{tree}"),common:common))
    #expect(throws: GitFailure.self) { try f.repo.integrate(plan) }
    #expect(try f.tip("master") == plan.target.oid)
    #expect(try f.repo.pendingIntegration() == nil)
    try f.git("switch","master")
    try f.write("conflict","a.txt")
    try f.git("commit","-am","Conflict")
    try f.git("push","origin","master")
    try f.git("switch","agent/ui")
    #expect(throws: GitFailure.self) { try f.plan() }
    #expect(try f.repo.worktrees().count == 1)
}
