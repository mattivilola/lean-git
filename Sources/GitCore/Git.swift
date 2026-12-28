import Foundation
import Synchronization

public struct GitFailure: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = message }
}

/// The Git commands one task starts, so tests can hold operations to a process budget.
final class ProcessTrace: Sendable {
    private let calls = Mutex<[[String]]>([])
    var commands:[[String]] { calls.withLock { $0 } }
    func record(_ arguments:[String]) { calls.withLock { $0.append(arguments) } }
}

public struct Repository: Hashable, Sendable {
    // Task-local because tests run in parallel.
    @TaskLocal static var trace: ProcessTrace?
    public let path: String
    public var name: String { URL(filePath: path).lastPathComponent }
    public init(_ path: String) {
        self.path = URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    func resolvedURL(_ name:String) throws -> URL {
        let root = URL(filePath:path)
        let url = root.appending(path:name)
        try requireState(url.standardizedFileURL.path == path+"/"+name &&
                         url.resolvingSymlinksInPath().path == url.path &&
                         !name.split(separator:"/").contains(where:{ $0.lowercased() == ".git" }),
                         "Resolve nonstandard paths in Git.")
        return url
    }

    /// External editors receive only regular files in this checkout, never a symlink target.
    public func workingFile(_ name:String) -> URL? {
        guard let url = try? resolvedURL(name),
              (try? url.resourceValues(forKeys:[.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return url
    }

    // Resolve the active developer directory once. Avoid shell lookup and repository-controlled executables.
    private static let executable: URL = {
        let fallback = URL(filePath: "/usr/bin/git")
        let lookup = Process()
        lookup.executableURL = URL(filePath: "/usr/bin/xcrun")
        lookup.arguments = ["--find","git"]
        lookup.environment = ["PATH":"/usr/bin:/bin"]
        let pipe = Pipe()
        lookup.standardOutput = pipe
        lookup.standardError = FileHandle.nullDevice
        do { try lookup.run() } catch { return fallback }
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .newlines)
        lookup.waitUntilExit()
        guard lookup.terminationStatus == 0, path.hasPrefix("/"),
              path.hasSuffix("/usr/bin/git"), FileManager.default.isExecutableFile(atPath: path) else { return fallback }
        return URL(filePath:path)
    }()

    // The default path is network-free. Interactive actions opt into normal Git configuration.
    func run(_ arguments: [String], limit: Int = 16 << 20, preview: Bool = false, acceptDiff: Bool = false, interactive: Bool = false, extra: [String:String] = [:]) throws -> Data {
        try Task.checkCancellation()
        let child = Process()
        child.executableURL = Self.executable
        child.arguments = ["--no-pager", "--no-optional-locks", "--no-lazy-fetch", "--literal-pathspecs",
                           "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                           "-c", "log.showSignature=false", "-c", "color.ui=false",
                           "-c", "protocol.allow=never", "-C", path] + arguments
        child.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LC_ALL": "C",
                             "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": ""]
        if interactive {
            guard ProcessInfo.processInfo.environment["LEANGIT_PROFILE"] == nil else { throw GitFailure("Read-only profile session.") }
            child.currentDirectoryURL = URL(filePath:path)
            child.arguments = ["--no-pager","-c","color.ui=false",
                               "-c","core.fsmonitor=false","-c","submodule.recurse=false"] + arguments
            var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
            env["GIT_TERMINAL_PROMPT"] = "0"
            env["GIT_SSH_COMMAND"] = nil
            env["LC_ALL"] = "C"
            env["GIT_NO_REPLACE_OBJECTS"] = "1"
            child.environment = env.merging(extra) { _, value in value }
        } else { child.environment?["GIT_NO_REPLACE_OBJECTS"] = "1" }
        let output = Pipe()
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        child.standardInput = FileHandle.nullDevice
        Self.trace?.record(arguments)
        try child.run()
        let handle = output.fileHandleForReading
        defer {
            try? handle.close()
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        let deadline = DispatchTime.now() + .seconds(interactive ? 300 : 30)
        var data = Data()
        var fd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while true {
            try Task.checkCancellation()
            guard DispatchTime.now() < deadline else { throw GitFailure("Git timed out. Refresh to try again.") }
            let ready = poll(&fd, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready >= 0 else { throw GitFailure("Could not read the Git response.") }
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > limit {
                if preview { return data.prefix(limit) + Data("\n… Preview limited. Open the file to read more.".utf8) }
                throw GitFailure("This result is too large to display safely. Narrow the comparison.")
            }
        }
        child.waitUntilExit()
        guard child.terminationStatus == 0 || (acceptDiff && child.terminationStatus == 1) else {
            if interactive { throw GitFailure("Git stopped during " + (arguments.first(where: { !$0.contains("=") && !$0.hasPrefix("-") }) ?? "operation") + ". Check repository permissions, hooks and credentials. Refresh before retrying.") }
            throw GitFailure("Git could not complete \(arguments.first ?? "the request"). Check the checkout, local history and Command Line Tools.")
        }
        if acceptDiff && child.terminationStatus == 1 && arguments.first == "merge-tree" &&
            data.split(separator:0).count < 2 {
            throw GitFailure("Git reported an unresolved merge. Inspect conflicts before proceeding.")
        }
        return data
    }

    func text(_ args: [String]) throws -> String {
        var value = String(decoding: try run(args), as: UTF8.self)
        if value.last == "\n" { value.removeLast() }
        return value
    }

    public func root() throws -> Repository {
        Repository(try text(["rev-parse","--show-toplevel"]))
    }

    func directories() throws -> [String] {
        let paths = try text(["rev-parse","--path-format=absolute","--absolute-git-dir","--git-common-dir","--show-toplevel"]).components(separatedBy:"\n")
        try requireState(paths.count == 3 && paths.allSatisfy { $0.hasPrefix("/") },"Unsupported checkout path.")
        return paths
    }

    public func watchPaths() throws -> [String] {
        Array(Set(try directories().prefix(2))).sorted()
    }

    public func workspace(count:Int, cached:Snapshot? = nil) async throws -> (Snapshot,Integration?,[BranchSave],[String],Bool) {
        async let branches = refs()
        async let checkouts = worktrees()
        let paths = try directories()
        let store = try OperationStore(self,paths:paths)
        let root = Repository(paths[2])
        try requireState(root == self,"Open the root of the checkout.")
        return (try await snapshotAtRoot(count:count,cached:cached,trees:checkouts,refs:branches), try pendingIntegration(store), try savedBranches(store),
                Array(Set(paths.prefix(2))).sorted(),["rebase-merge","rebase-apply","MERGE_HEAD","CHERRY_PICK_HEAD","REVERT_HEAD"].contains {
                    FileManager.default.fileExists(atPath:paths[0]+"/"+$0)
                })
    }

    public func refs() throws -> [Reference] {
        let lines = try text(["for-each-ref","--format=%(refname)%00%(objectname)%00%(*objectname)%00%(symref)",
                              "refs/heads","refs/remotes","refs/tags"])
        return lines.split(separator: "\n").compactMap { row in
            let f = row.split(separator: "\0", omittingEmptySubsequences: false)
            guard f.count == 4, f[3].isEmpty else { return nil }
            return Reference(name: String(f[0]), oid: String(f[2].isEmpty ? f[1] : f[2]))
        }
    }

    public func worktrees() throws -> [Checkout] {
        let bytes = try run(["worktree","list","--porcelain","-z"])
        return String(decoding: bytes, as: UTF8.self).components(separatedBy: "\0\0").compactMap { block in
            let fields = block.split(separator: "\0").map(String.init)
            guard let first = fields.first, first.hasPrefix("worktree "), !fields.contains("bare") else { return nil }
            let branch = fields.first { $0.hasPrefix("branch ") }.map { String($0.dropFirst(7)) }
            let head = fields.first { $0.hasPrefix("HEAD ") }.map { String($0.dropFirst(5)) }
            return Checkout(path: String(first.dropFirst(9)), branch: branch, oid: head ?? "")
        }
    }

    public func snapshot(count: Int = 300) throws -> Snapshot {
        let root = try root()
        return try root.snapshotAtRoot(count:count,trees:root.worktrees(),refs:root.refs())
    }

    private func snapshotAtRoot(count:Int, cached:Snapshot? = nil, trees:[Checkout], refs:[Reference]) throws -> Snapshot {
        let root = self
        guard let current = trees.first(where: { Repository($0.path) == root }) else {
            throw GitFailure("Choose a local working checkout.")
        }
        // Avoid another log walk and graph layout when returning to an unchanged tab.
        if let cached, cached.requested == count, cached.current == current,
           cached.refs == refs, cached.trees == trees { return cached }
        var tips = ["--branches","--tags","--remotes"]
        if !current.oid.isEmpty && current.oid.contains(where: { $0 != "0" }) { tips.append(current.oid) }
        // --topo-order walks all of history before the first row when there is no commit-graph. Date order only reads
        // what is shown, but clock skew can put a parent above its child, which would break the graph.
        let commits = try Commit.childrenFirst(root.history(tips: tips, count: count, topological: false))
        return Snapshot(current: current, trees: trees, refs: refs, commits: commits, requested: count)
    }

    func history(tips: [String], count: Int, topological: Bool = true) throws -> [Commit] {
        let data = try run(["log","--no-show-signature","--no-notes","--no-decorate"] + (topological ? ["--topo-order"] : []) +
                           ["--format=%H%x00%P%x00%an%x00%at%x00%s","-z","-n",String(count)] + tips + ["--"])
        return data.isEmpty ? [] : try Commit.parse(data)
    }

    public func compare(_ source: Reference, into target: Reference) throws -> Comparison {
        try validate([source, target])
        let bases = try text(["merge-base","--all",target.oid,source.oid]).split(separator:"\n")
        guard bases.count == 1, let first = bases.first else {
            throw GitFailure("No unique merge base. Check for shallow, unrelated or criss-cross history.")
        }
        let base = String(first)
        // One bounded walk supplies both the list and total on ordinary agent branches.
        let range = target.oid+".."+source.oid
        let incoming = try history(tips:[range],count:301)
        var count = incoming.count
        if count > 300 {
            guard let total = Int(try text(["rev-list","--count",range,"--"])), total >= count else {
                throw GitFailure("Incomplete incoming history. Refresh the review.")
            }
            count = total
        }
        let files = try changes(from: base, to: source.oid)
        try validate([source, target])
        return Comparison(source: source, target: target, base: base, count: count, incoming: Array(incoming.prefix(300)), files: files)
    }

    public func validate(_ pair: [Reference]) throws {
        guard pair.allSatisfy({ $0.local || $0.remote }) else { throw GitFailure("Select two branch references.") }
        let resolved = try text(["show-ref","--verify","--"] + pair.map(\.name))
        let actual = Set(resolved.components(separatedBy: "\n"))
        guard pair.allSatisfy({ actual.contains($0.oid + " " + $0.name) }) else {
            throw GitFailure("A branch moved. Refresh and review the new tips.")
        }
    }

    private var diffOptions: [String] {
        ["--no-color","--no-ext-diff","--no-textconv","--ignore-submodules=dirty","--no-renames"]
    }

    public func changes(from before: String?, to after: String) throws -> [Change] {
        let range = try revisions(before, after)
        let result = try run(range + diffOptions + ["--name-status","-z","--"])
        return try Change.parse(result)
    }

    public func patch(from before: String?, to after: String, path file: String) throws -> String {
        let args = try revisions(before, after) + diffOptions + ["-p","--",file]
        return String(decoding: try run(args, limit: 2 << 20, preview: true), as: UTF8.self)
    }

    private func revisions(_ before: String?, _ after: String) throws -> [String] {
        guard [before,after].compactMap({$0}).allSatisfy(isObjectID)
        else { throw GitFailure("Invalid revision.") }
        if let before { return ["diff",before,after] }
        return ["diff-tree","--root","--no-commit-id","-r",after]
    }
}

extension Repository {
    /// Walk the current set of local tips once, deduplicating shared ancestors in Git.
    public func recentCommits(head:String, now:Date = Date()) throws -> [Int] {
        let end = Int(now.timeIntervalSince1970)
        let start = end - 86400
        var args = ["log","--no-show-signature","--no-notes","--format=%ct","--since=@"+String(start),
                    "--branches","--tags","--remotes"]
        if head.contains(where: { $0 != "0" }) {
            _ = try revisions(nil,head)
            args.append(head)
        }
        return try text(args+["--"]).split(separator:"\n").compactMap { Int($0) }
            .filter { $0 > start && $0 <= end }.sorted(by:>)
    }
}
