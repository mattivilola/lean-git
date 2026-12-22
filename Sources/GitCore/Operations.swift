import Foundation
import CryptoKit

func requireState(_ valid: Bool, _ message: String) throws {
    guard valid else { throw GitFailure(message) }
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
    func headRef() throws -> Reference {
        let name = try text(["symbolic-ref","--quiet","HEAD"])
        let oid = try text(["rev-parse","--verify","HEAD"])
        try requireState(name.hasPrefix("refs/heads/"),"Choose a local branch first.")
        return Reference(name:name,oid:oid)
    }
    func ensureReady() throws {
        try requireState(try root() == self,"The checkout path changed.")
        let dir = try text(["rev-parse","--absolute-git-dir"])
        for item in ["index.lock","MERGE_HEAD","CHERRY_PICK_HEAD","REVERT_HEAD","rebase-merge","rebase-apply","sequencer","BISECT_LOG"] {
            try requireState(!FileManager.default.fileExists(atPath:dir+"/"+item),"Finish the current Git operation first (\(item)).")
        }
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
        try requireState(try headRef() == current,"The active checkout changed. Review it again.")
    }
}
