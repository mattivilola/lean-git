import Foundation
import CryptoKit

public struct BranchSave: Codable, Sendable, Identifiable {
    public let id: String
    public let branch: Reference
    public let incarnation: String
    public let fingerprint: String
    public let backup: String
    public var stash: String?
    public var phase: String
}

public struct SwitchPlan: Sendable {
    public let from, to: Reference
    public let dirty: Bool
    public let restore: BranchSave?
    let fingerprint: String
}

extension Repository {
    public func savedBranches() throws -> [BranchSave] {
        try savedBranches(OperationStore(self))
    }
    func savedBranches(_ store:OperationStore) throws -> [BranchSave] {
        guard FileManager.default.fileExists(atPath:store.checkout.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at:store.checkout,includingPropertiesForKeys:nil)
            .filter { $0.lastPathComponent.hasPrefix("save-") && $0.pathExtension == "json" }
            .compactMap { try store.load($0) as BranchSave? }.filter { $0.phase != "restored" }
    }

    private func branchIdentity(_ ref:Reference) throws -> String {
        let dir = try text(["rev-parse","--path-format=absolute","--git-common-dir"])
        let url = URL(filePath:dir).appending(path:"logs/"+ref.name)
        let info = try FileManager.default.attributesOfItem(atPath:url.path)
        guard let birth = info[.creationDate] as? Date, let inode = info[.systemFileNumber] as? NSNumber else {
            throw GitFailure("Cannot verify this branch’s identity. Keep edits in their original worktree.")
        }
        let last = try text(["reflog","show","-1","--format=%H %gs",ref.name])
        try requireState(!last.isEmpty,"Branch recovery needs an active reflog.")
        return identity("\(inode)-\(birth.timeIntervalSince1970)-"+last)
    }

    // Hash exact on-disk bytes as well as the staged index. Refuse states that stash cannot round-trip reliably.
    private func fingerprint() throws -> String {
        let status = try statusBytes()
        if status.isEmpty { return "" }
        let index = try run(["ls-files","--stage","-z"])
        let flags = try run(["ls-files","-v","-z"])
        try requireState(!flags.split(separator:0).contains { $0.first != 72 },
                         "Sparse, unmerged or assume-unchanged entries need manual switching.")
        var digest = SHA256()
        digest.update(data:index)
        digest.update(data:status)
        let paths = try run(["ls-files","-m","-d","-o","--exclude-standard","-z"])
        for entry in paths.split(separator:0) {
            guard let file = String(data:entry,encoding:.utf8), !file.hasSuffix("/") else {
                throw GitFailure("A nested checkout or unsupported path requires manual switching.")
            }
            let url = URL(filePath:path).appending(path:file)
            digest.update(data:entry)
            if let info = try? FileManager.default.attributesOfItem(atPath:url.path) {
                try requireState(info[.type] as? FileAttributeType == .typeRegular,
                                 "Submodules, symlinks or special files have local changes. Switch manually.")
                let handle = try FileHandle(forReadingFrom:url)
                defer { try? handle.close() }
                var hash = SHA256()
                while let data = try handle.read(upToCount:1<<20), !data.isEmpty { hash.update(data:data) }
                digest.update(data:Data(hash.finalize()))
                digest.update(data:Data(String(describing:info[.posixPermissions]).utf8))
            }
        }
        return digest.finalize().map { String(format:"%02x",$0) }.joined()
    }

    public func stash(_ copy:WorkingCopy) throws -> String {
        try withReadyCheckout(copy.branch) { store in
            let now = try workingCopy()
            try requireState(now.edits == copy.edits && now.index == copy.index && !now.conflicts,"Changes moved. Reload before stashing.")
            let saved = try savedBranches(store)
            try requireState(!saved.contains { $0.branch.name == copy.branch.name },"This branch already has a save. Check Recovery.")
            let stamp = try fingerprint()
            try requireState(!stamp.isEmpty,"No changes to save.")
            let plan = SwitchPlan(from:copy.branch,to:copy.branch,dirty:true,restore:nil,fingerprint:stamp)
            _ = try saveEdits(plan,store:store)
            try requireState(try statusBytes().isEmpty,"Further edits found. Inspect Recovery before restoring.")
            return "Saved work on "+copy.branch.short+" · Restore it in Recovery"
        }
    }

    public func prepareSwitch(to target:Reference) throws -> SwitchPlan {
        let from = try ensureReady().head
        try requireState(from.local,"Choose a local branch first.")
        try requireState(target.local && from.name != target.name,"Choose a different local branch.")
        try validate([from,target])
        try ensureFree(target)
        let saved = try savedBranches()
        let stamp = try fingerprint()
        if let prior = saved.first(where:{ $0.branch.name == from.name }) {
            try requireState(stamp.isEmpty && prior.phase == "saved" && prior.branch == from,
                             "This branch already has a pending save. Review recovery before leaving.")
        }
        let restore = saved.first { $0.branch.name == target.name }
        if let restore {
            try requireState(restore.phase == "saved" && restore.branch == target,
                             "There is a saved copy at \(restore.branch.oid.prefix(9)). The branch moved or recovery was interrupted. Open Recovery.")
            try requireState(try branchIdentity(target) == restore.incarnation,
                             "Branch identity changed. The original save is preserved for recovery.")
        }
        if !stamp.isEmpty { _ = try branchIdentity(from) }
        return SwitchPlan(from:from,to:target,dirty:!stamp.isEmpty,restore:restore,fingerprint:stamp)
    }

    // Before Git clears any path, independently pin an index tree and a complete worktree tree.
    // The alternate index never replaces the user's index.
    private func saveEdits(_ plan:SwitchPlan, store:OperationStore) throws -> BranchSave {
        let id = UUID().uuidString
        let ref = "refs/lean-git/saves/"+id
        let tempIndex = store.checkout.appending(path:"index-"+id)
        defer { try? FileManager.default.removeItem(at:tempIndex) }
        let env = ["GIT_INDEX_FILE":tempIndex.path]
        let index = try action(["write-tree"])
        try action(["read-tree",index],env:env)
        try action(["add","-A","--","."],env:env)
        let tree = try action(["write-tree"],env:env)
        let staged = try action(["commit-tree",index,"-p",plan.from.oid,"-m","Lean Git index "+id])
        let backup = try action(["commit-tree",tree,"-p",plan.from.oid,"-p",staged,"-m","Lean Git recovery "+id])
        try action(["update-ref",ref,backup,""])
        try requireState(try text(["rev-parse",ref+"^{tree}"]) == tree,"Could not verify the recovery tree.")
        var save = BranchSave(id:id,branch:plan.from,incarnation:try branchIdentity(plan.from),
                              fingerprint:plan.fingerprint,backup:ref,phase:"saving")
        try verifyOwner(plan.from)
        try requireState(try fingerprint() == plan.fingerprint,"Edits changed. Review them again before switching.")
        try store.save(save,store.shelf(plan.from.name))
        try action(["stash","push","--include-untracked","-m","Lean Git "+id])
        let matches = try text(["stash","list","--format=%H%x00%gs"]).split(separator:"\n").filter { $0.hasSuffix("Lean Git "+id) }
        guard matches.count == 1, let record = matches.first, let oid = record.split(separator:"\0").first else {
            throw GitFailure("Unable to identify the new stash. The backup is preserved in Recovery.")
        }
        let stash = String(oid)
        try requireState(try text(["rev-parse",stash+"^1"]) == plan.from.oid,"The saved branch changed.")
        try requireState(try text(["rev-parse",stash+"^2^{tree}"]) == index,"The saved index changed.")
        try action(["update-ref","refs/lean-git/stashes/"+id,stash,""])
        save.stash = stash
        save.phase = "saved"
        try store.save(save,store.shelf(plan.from.name))
        return save
    }

    public func switchBranch(_ plan:SwitchPlan, carry:Bool = false) throws -> String {
        let store = try OperationStore(self)
        return try store.locked {
            let fresh = try prepareSwitch(to:plan.to)
            try requireState(fresh.from == plan.from && fresh.fingerprint == plan.fingerprint &&
                             fresh.restore?.id == plan.restore?.id,"The checkout changed. Preview the switch again.")
            try requireState(!carry || fresh.restore == nil,"Cannot mix carried work and a pending save.")
            if plan.dirty && !carry { _ = try saveEdits(plan,store:store) }
            try verifyOwner(plan.from)
            try ensureFree(plan.to)
            try validate([plan.from,plan.to])
            if !carry { try requireState(try statusBytes().isEmpty,"New changes appeared. Work is saved. Check the original checkout.") }
            do { try action(["switch","--no-guess","--no-overwrite-ignore","--no-recurse-submodules",plan.to.short]) }
            catch {
                throw GitFailure("Git stopped the switch. Check for file collisions or hooks. Any saved edits remain in Recovery.")
            }
            try verifyOwner(plan.to)
            if let save = fresh.restore { return try restoreEdits(save,store:store) }
            return "Switched to "+plan.to.short+(plan.dirty && !carry ? " · Saved work on "+plan.from.short : "")
        }
    }

    private func restoreEdits(_ original:BranchSave,store:OperationStore) throws -> String {
        var save = original
        try ensureReady(save.branch)
        try requireState(try statusBytes().isEmpty,"There are new changes here. The original save was left untouched.")
        try requireState(try branchIdentity(save.branch) == save.incarnation,"Branch identity changed. Review the saved copy.")
        guard save.phase == "saved", let stash = save.stash else { throw GitFailure("Restoration already attempted. Inspect the worktree and saved copy.") }
        try requireState(try text(["rev-parse","refs/lean-git/stashes/"+save.id]) == stash,"Saved stash was moved. Use Recovery.")
        let paths = try run(["ls-tree","-rz","--name-only",stash+"^3"])
        for entry in paths.split(separator:0) {
            guard let file = String(data:entry,encoding:.utf8) else { throw GitFailure("Unsupported saved path.") }
            let local = URL(filePath:path).appending(path:file).path
            var details = stat()
            try requireState(lstat(local,&details) != 0 && errno == ENOENT,"An existing file blocks restoration. The save is intact.")
        }
        save.phase = "restoring"
        try store.save(save,store.shelf(save.branch.name))
        try action(["stash","apply","--index",stash])
        try verifyOwner(save.branch)
        try requireState(try fingerprint() == save.fingerprint,"Restored content differs. Inspect the worktree. Recovery copies retained.")
        save.phase = "restored"
        try store.save(save,store.shelf(save.branch.name))
        return "Restored staged and unstaged work on "+save.branch.short
    }

    public func restoreCurrentSave() throws -> String {
        let store = try OperationStore(self)
        return try store.locked {
            let current = try headRef()
            guard let save:BranchSave = try store.load(store.shelf(current.name)) else { throw GitFailure("No save for the current branch.") }
            return try restoreEdits(save,store:store)
        }
    }

    public func keepForManualRecovery(_ saved:BranchSave) throws {
        let store = try OperationStore(self)
        try store.locked {
            let file = store.shelf(saved.branch.name)
            guard var item:BranchSave = try store.load(file), item.id == saved.id else { throw GitFailure("Save changed.") }
            try store.save(item,store.checkout.appending(path:"archive-"+item.id+".json"))
            item.phase = "restored"
            try store.save(item,file)
        }
    }
}
