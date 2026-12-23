import Foundation
import Testing
@testable import GitCore

/// Create the large destination directly in the object database so fixture setup
/// does not warm the filesystem with a corresponding checkout.
private extension Fixture {
    func makeTree(_ entries:String) throws -> String {
        try write(entries,".git/entries")
        let input = try FileHandle(forReadingFrom:path.appendingPathComponent(".git/entries"))
        defer { try? input.close() }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(filePath:"/usr/bin/git")
        p.arguments = ["-C",path.path,"mktree"]
        p.environment = ["HOME":path.path,"GIT_CONFIG_NOSYSTEM":"1","PATH":"/usr/bin:/bin"]
        p.standardInput = input
        p.standardOutput = pipe
        try p.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let id = String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.newlines)
        try #require(p.terminationStatus == 0 && isObjectID(id))
        return id
    }
}

@Test(.enabled(if:ProcessInfo.processInfo.environment["LEANGIT_BENCH_MERGE"] == "1"))
func benchmarkMergeCheckout() throws {
    let f = try Fixture()
    defer { try? f.remove() }
    try f.setupSparse()
    try f.write(String(repeating:"0123456789abcdef",count:832),".git/payload")
    let blob = String(decoding:try f.git("hash-object","-w",".git/payload"),as:UTF8.self).trimmingCharacters(in:.newlines)
    let sub = try f.makeTree((0..<100).map { "100644 blob \(blob)\tfile-\($0)\n" }.joined())
    let groups = Int(ProcessInfo.processInfo.environment["LEANGIT_BENCH_GROUPS"] ?? "90") ?? 90
    try #require((1...90).contains(groups))
    let tree = try f.makeTree("100644 blob \(f.tip("master:a.txt"))\ta.txt\n" +
                             (0..<groups).map { "040000 tree \(sub)\tdir-\($0)\n" }.joined())
    let base = String(decoding:try f.git("commit-tree",tree,"-p","master","-m","Large destination"),as:UTF8.self)
        .trimmingCharacters(in:.newlines)
    for i in 1...27 { try f.write("incoming","incoming-\(i)") }
    try f.git("add",".")
    try f.git("commit","-m","Incoming files")
    try f.dirty()
    let state = try f.state()
    var result: String?
    for (i,sparse) in [true,false].enumerated() {
        let name = "destination-\(i)"
        try f.git("branch",name,base)
        try f.git("push","--set-upstream","origin",name)
        if !sparse {
            try f.git("config","core.hooksPath",f.path.appendingPathComponent(".git/hooks").path)
        }
        let target = Reference(name:"refs/heads/"+name,oid:base)
        let plan = try f.repo.prepareMerge(f.repo.headRef(),into:target)
        let progress = MergeProgress(plan)
        _ = try f.repo.integrate(plan,progress:progress)
        progress.finish()
        let timing = progress.snapshot()
        try #require(timing.timings[1].step == (sparse ? .sparseCheckout : .checkout))
        print("MERGE_BENCH groups=\(groups) sparse=\(sparse) total=\(timing.elapsed) prepare=\(timing.timings[1].duration) cleanup=\(timing.timings.last!.duration)")
        #expect(try f.tip("origin/"+name) == f.tip(name))
        #expect(try f.tip(name+"^{tree}") == (result ?? plan.tree))
        #expect(try f.state() == state)
        result = plan.tree
    }
}
