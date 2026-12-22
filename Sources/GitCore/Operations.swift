import Foundation
import CryptoKit

func requireState(_ valid: Bool, _ message: String) throws {
    guard valid else { throw GitFailure(message) }
}

func isObjectID(_ value: String) -> Bool {
    [40,64].contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

func requireOwner(_ head: Reference, _ owner: Reference) throws {
    try requireState(head == owner,"The active checkout changed. Review it again.")
}

struct Position {
    // Git directory, common directory and top level.
    let paths: [String]
    // Named "HEAD" when detached.
    let head: Reference
}

func identity(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// Operation journals are private to the app user. Never interpret a repository file as a recovery command.
struct OperationStore {
    let directory: URL
    let checkout: URL
    init(_ repo: Repository) throws {
        try self.init(repo,paths:repo.directories())
    }
    init(_ repo: Repository, paths:[String]) throws {
        let gitDir = paths[0], common = paths[1]
        let root = try FileManager.default.url(for:.applicationSupportDirectory, in:.userDomainMask,
                                               appropriateFor:nil,create:true)
        directory = root.appending(path:"Lean Git/Operations/"+identity(common))
        checkout = directory.appending(path:identity(gitDir+"\0"+repo.path))
    }
    func save<T: Encodable>(_ value:T, _ path:URL) throws {
        try JSONEncoder().encode(value).write(to:path,options:.atomic)
    }
    func load<T: Decodable>(_ path:URL) throws -> T? {
        guard FileManager.default.fileExists(atPath:path.path) else { return nil }
        return try JSONDecoder().decode(T.self,from:Data(contentsOf:path))
    }
    func locked<T>(_ action: () throws -> T) throws -> T {
        try requireState(ProcessInfo.processInfo.environment["LEANGIT_PROFILE"] == nil,"Read-only profile session.")
        try FileManager.default.createDirectory(at:checkout, withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd = open(directory.appending(path:"lock").path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0o600)
        try requireState(fd >= 0,"Cannot lock the operation journal.")
        defer { close(fd) }
        try requireState(flock(fd,LOCK_EX|LOCK_NB)==0,"Another Lean Git operation is running in this repository.")
        return try action()
    }
    var merge: URL { checkout.appending(path:"integration.json") }
    func shelf(_ branch:String) -> URL { checkout.appending(path:"save-"+identity(branch)+".json") }
}

extension Repository {
    @discardableResult
    func action(_ args:[String], env:[String:String] = [:]) throws -> String {
        var result = String(decoding:try run(args,interactive:true,extra:env),as:UTF8.self)
        if result.last == "\n" { result.removeLast() }
        return result
    }
    // One process for the paths and the head that writes check.
    func position() throws -> Position {
        let rows = try text(["rev-parse","--path-format=absolute","--absolute-git-dir","--git-common-dir","--show-toplevel",
                             "HEAD","--symbolic-full-name","HEAD"]).components(separatedBy:"\n")
        try requireState(rows.count == 5 && rows.prefix(3).allSatisfy { $0.hasPrefix("/") } && isObjectID(rows[3]),
                         "Unsupported checkout path.")
        return Position(paths:Array(rows.prefix(3)),head:Reference(name:rows[4],oid:rows[3]))
    }
    func headRef() throws -> Reference {
        let head = try position().head
        try requireState(head.local,"Choose a local branch first.")
        return head
    }
    @discardableResult
    func ensureReady(_ owner:Reference? = nil) throws -> Position {
        let now = try position()
        try requireState(Repository(now.paths[2]) == self,"The checkout path changed.")
        for item in ["index.lock","MERGE_HEAD","CHERRY_PICK_HEAD","REVERT_HEAD","rebase-merge","rebase-apply","sequencer","BISECT_LOG"] {
            try requireState(!FileManager.default.fileExists(atPath:now.paths[0]+"/"+item),"Finish the current Git operation first (\(item)).")
        }
        if let owner { try requireOwner(now.head,owner) }
        return now
    }
    func ensureFree(_ ref:Reference) throws {
        if let tree = try worktrees().first(where: { $0.branch == ref.name }) {
            throw GitFailure("\(ref.short) is checked out at \(tree.path). Open that worktree instead.")
        }
    }
    func statusBytes(includeIgnored:Bool = false) throws -> Data {
        try run(["status","--porcelain=v1","-z","--untracked-files=all","--ignore-submodules=none"] +
                (includeIgnored ? ["--ignored=matching"] : []))
    }
    func verifyOwner(_ current:Reference) throws {
        try requireOwner(headRef(),current)
    }
}
