import Foundation

public enum LocalAction: String, Sendable, Codable {
    case merge = "Merge"
    case rebase = "Rebase"
    case pick = "Cherry-pick"
    case revert = "Revert"
}

public struct ReplayStep: Sendable, Identifiable {
    public let commit: Commit
    public var id:String { commit.id }
    public var fixup = false
}

public struct HistoryPlan: Sendable {
    public let action: LocalAction
    public let owner: Reference
    public let target: Reference?
    public let tip: String
    public let steps:[ReplayStep]
    public let base: String
}

public struct ProgressState: Sendable, Equatable {
    public let action: LocalAction?
    public let head: String
    public let files: [String]
    public let staged: [Change]
    public let backup: String?
    let stamp: String
    let index: Data
    public var ongoing: Bool { action != nil || !files.isEmpty }
}

private struct HistoryRecord: Codable {
    let owner: Reference
    let action: LocalAction
    let tip, backup:String
    var finished:Bool
    var affected:[Data]?
}

extension Repository {
    private func cleanForHistory(_ owner:Reference) throws {
        try requireState(try statusBytes().isEmpty,"Commit or stash all changes before changing history.")
        try requireState(try !savedBranches().contains { $0.branch.name == owner.name },
                         "Restore or retire saved work on this branch before moving it.")
    }

    // A rebase temporarily checks out the target, which can overwrite ignored files.
    private func protectIgnored(_ from:String, _ to:String) throws {
        let ignored = try run(["ls-files","--others","--ignored","--exclude-standard","--directory","-z"])
        guard !ignored.isEmpty else { return }
        let paths = try run(["diff","--no-renames","--no-ext-diff","--no-textconv","--name-only","-z",from,to,"--"])
        func components(_ list:Data) throws -> [String] {
            try list.split(separator:0).map {
                guard let name = String(data:$0,encoding:.utf8) else { throw GitFailure("Check non-UTF-8 paths in Git.") }
                return name.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"/")) + "/"
            }
        }
        let entries = try components(ignored).sorted()
        let names = try components(paths).sorted()
        var i = 0, j = 0
        while i < entries.count && j < names.count {
            let a = entries[i], b = names[j]
            try requireState(!a.hasPrefix(b) && !b.hasPrefix(a),"An ignored path overlaps the checkout. Move it to safety first.")
            if a < b { i += 1 } else { j += 1 }
        }
    }

    public func historyPlan(_ kind:LocalAction, owner:Reference, target:Reference? = nil, commit:String? = nil) throws -> HistoryPlan {
        try ensureReady()
        try verifyOwner(owner)
        try cleanForHistory(owner)
        if kind == .merge || kind == .rebase {
            guard let target, target.name != owner.name else { throw GitFailure("Choose a different branch.") }
            try validate([target,owner])
            let bases = try text(["merge-base","--all",owner.oid,target.oid]).split(separator:"\n")
            guard bases.count == 1, let first = bases.first else { throw GitFailure("These tips need a unique common ancestor.") }
            let base = String(first)
            let range = kind == .merge ? owner.oid+".."+target.oid : target.oid+".."+owner.oid
            let commits = try history(tips:[range],count:201)
            try requireState(commits.count <= 200,"Review this larger history in Git first. The limit is 200 commits.")
            if kind == .rebase {
                try requireState(commits.allSatisfy { $0.parents.count == 1 },"This range contains merges. Use Git to preserve merge topology.")
                try requireState(base != target.oid || !commits.isEmpty,"No commits to rebase.")
            } else { try requireState(!commits.isEmpty,"Already merged.") }
            return HistoryPlan(action:kind,owner:owner,target:target,tip:target.oid,
                               steps:commits.reversed().map { ReplayStep(commit:$0) },base:base)
        }
        guard let commit, commit.count == owner.oid.count, commit.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let chosen = try history(tips:[commit],count:1).first, chosen.id == commit, chosen.parents.count <= 1 else {
            throw GitFailure("Select one ordinary commit. Merge commits require a mainline parent.")
        }
        return HistoryPlan(action:kind,owner:owner,target:nil,tip:commit,steps:[ReplayStep(commit:chosen)],base:owner.oid)
    }

    private func recordURL(_ store:OperationStore) -> URL { store.checkout.appending(path:"history.json") }

    public func beginHistory(_ plan:HistoryPlan, replay:[ReplayStep]? = nil) throws -> String {
        try withReadyCheckout(plan.owner) { store in
            let fresh = try historyPlan(plan.action,owner:plan.owner,target:plan.target,commit:plan.tip)
            let steps = replay ?? plan.steps
            try requireState(fresh.tip == plan.tip && fresh.base == plan.base && steps.map(\.id).sorted() == fresh.steps.map(\.id).sorted()
                            && steps.first?.fixup != true,"History changed or invalid replay order. Preview again.")
            let ref = "refs/lean-git/history/"+UUID().uuidString
            try action(["update-ref",ref,plan.owner.oid,""])
            var record = HistoryRecord(owner:plan.owner,action:plan.action,tip:plan.tip,backup:ref,finished:false)
            try store.save(record,recordURL(store))
            var args = ["-c","rerere.enabled=false","-c","merge.autoStash=false"]
            var env = ["GIT_EDITOR":"/usr/bin/true","GIT_MERGE_AUTOEDIT":"no"]
            let todo = store.checkout.appending(path:"todo-"+UUID().uuidString)
            defer { if FileManager.default.fileExists(atPath:todo.path) { try? FileManager.default.removeItem(at:todo) } }
            switch plan.action {
            case .merge:
                args += ["merge","--no-ff","--no-autostash","--no-overwrite-ignore","--no-edit","-m",
                         "Merge "+(plan.target?.short ?? plan.tip)+" into "+plan.owner.short,plan.tip]
            case .rebase:
                args += ["-c","rebase.autoSquash=false","-c","rebase.updateRefs=false","rebase","--merge",
                         "--no-autostash","--no-update-refs","--no-rebase-merges","--no-autosquash","--no-fork-point",
                         "--reapply-cherry-picks","--empty=stop"]
                if !steps.isEmpty {
                    let lines = steps.map { ($0.fixup ? "fixup " : "pick ")+$0.id+"\n" }.joined()
                    try Data(lines.utf8).write(to:todo,options:.withoutOverwriting)
                    // Both arguments are paths supplied as environment data or by Git. No user text is executed.
                    env["LEAN_GIT_TODO"] = todo.path
                    env["GIT_SEQUENCE_EDITOR"] = #"/bin/cp "$LEAN_GIT_TODO""#
                    args.append("--interactive")
                }
                args.append(plan.tip)
            case .pick: args += ["cherry-pick",plan.tip]
            case .revert: args += ["revert","--no-edit",plan.tip]
            }
            try verifyOwner(plan.owner)
            if let target = plan.target { try validate([target]) }
            try cleanForHistory(plan.owner)
            if plan.action == .rebase { try protectIgnored(plan.owner.oid,plan.tip) }
            do { try action(args,env:env) }
            catch {
                let paused = try progress()
                if paused.action == plan.action {
                    record.affected = paused.staged.map { Data($0.path.utf8) } + paused.files.map { Data($0.utf8) }
                    try store.save(record,recordURL(store))
                    return plan.action.rawValue+" paused. Open Resolve & Continue."
                }
                throw GitFailure("Git stopped. Inspect history before retrying. Original tip saved at "+ref)
            }
            let result = try headRef()
            try requireState(result.name == plan.owner.name,"Branch changed. Inspect the result.")
            if plan.action == .merge {
                let parents = try text(["show","-s","--format=%P",result.oid])
                try requireState(parents == plan.owner.oid+" "+plan.tip,"Unexpected merge parents. Inspect history.")
            }
            if plan.action == .rebase {
                try requireState(try text(["merge-base",plan.tip,result.oid]) == plan.tip,"Check the resulting ancestry.")
            }
            record.finished = true
            try store.save(record,recordURL(store))
            return plan.action.rawValue+" completed locally · "+String(result.oid.prefix(9))
        }
    }

    public func progress() throws -> ProgressState {
        let paths = try directories()
        let dir = URL(filePath:paths[0])
        let store = try OperationStore(self,paths:paths)
        let head = try text(["rev-parse","--verify","HEAD"])
        func readMarker(_ name:String) -> String? {
            guard let bytes = try? Data(contentsOf:dir.appending(path:name)), bytes.count < 4096 else { return nil }
            return String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.newlines)
        }
        let kind:LocalAction?
        let tip:String?
        if FileManager.default.fileExists(atPath:dir.appending(path:"rebase-merge").path) {
            kind = .rebase
            tip = readMarker("rebase-merge/onto")
        } else if let other = readMarker("MERGE_HEAD") { kind = .merge; tip = other }
        else if let other = readMarker("CHERRY_PICK_HEAD") { kind = .pick; tip = other }
        else if let other = readMarker("REVERT_HEAD") { kind = .revert; tip = other }
        else { kind = nil; tip = nil }
        let index = try run(["ls-files","--stage","-z"])
        let unmerged = try run(["ls-files","-u","-z"])
        var files = [String](), seen = Set<Data>()
        for row in unmerged.split(separator:0) {
            guard let tab = row.firstIndex(of:9), let file = String(data:row[(tab+1)...],encoding:.utf8) else {
                throw GitFailure("Unsupported conflict path. Resolve this operation in Git.")
            }
            if seen.insert(Data(file.utf8)).inserted { files.append(file) }
        }
        let staged = try Change.parse(run(["diff","--cached","--no-ext-diff","--no-textconv","--no-renames","--name-status","-z",head,"--"]))
        let record:HistoryRecord? = try store.load(recordURL(store))
        let branch = try text(["rev-parse","--abbrev-ref","HEAD"])
        var backup:String?
        if let record, !record.finished, record.action == kind, record.tip == tip,
           (kind == .rebase ? readMarker("rebase-merge/orig-head") == record.owner.oid && readMarker("rebase-merge/head-name") == record.owner.name :
              head == record.owner.oid && branch == record.owner.short),
           (try? text(["rev-parse","--verify",record.backup])) == record.owner.oid { backup = record.backup }
        let key = [path,head,branch,kind?.rawValue,tip,readMarker("rebase-merge/msgnum"),readMarker("REBASE_HEAD"),backup]
            .compactMap { $0 }.joined(separator:"\0")
        return ProgressState(action:kind,head:head,files:files,staged:staged,backup:backup,stamp:identity(key),index:index)
    }

    public func finishHistory(_ expected:ProgressState, abort:Bool) throws -> String {
        let store = try OperationStore(self)
        return try store.locked {
            let actual = try progress()
            guard actual == expected, let kind = actual.action, let backup = actual.backup,
                  var record:HistoryRecord = try store.load(recordURL(store)), record.backup == backup else {
                throw GitFailure("Operation changed or started outside Lean Git. Check the checkout before continuing.")
            }
            try validate([record.owner])
            try requireState(try pendingIntegration(store) == nil,"Review the pending integration first.")
            let affected = Set(record.affected ?? [])
            try requireState(actual.staged.allSatisfy { affected.contains(Data($0.path.utf8)) },
                             "Unrelated changes were staged. Save them separately before continuing or aborting.")
            try requireState(actual.files.isEmpty || abort,"Resolve every file before continuing.")
            let args:[String]
            switch kind {
            case .rebase: args = ["rebase"]
            case .merge: args = ["merge"]
            case .pick: args = ["cherry-pick"]
            case .revert: args = ["revert"]
            }
            if abort {
                if kind == .rebase { try protectIgnored(actual.head,record.owner.oid) }
                try requireState(try run(["ls-files","--others","--exclude-standard","-z"]).isEmpty,"Move untracked files to safety before aborting.")
                let changed = try run(["diff","--name-only","--no-ext-diff","--no-textconv","-z","--"]).split(separator:0)
                try requireState(changed.allSatisfy { actual.files.contains(String(decoding:$0,as:UTF8.self)) },
                                 "Save unrelated working edits before aborting.")
            } else {
                try requireState(try run(["diff","--name-only","--no-ext-diff","--no-textconv","-z","--"]).isEmpty,
                                 "Unstaged edits remain. Review the checkout before continuing.")
            }
            do {
                try action(["-c","rerere.enabled=false"]+args+[abort ? "--abort" : "--continue"],
                           env:["GIT_EDITOR":"/usr/bin/true","GIT_MERGE_AUTOEDIT":"no"])
            } catch {
                if !abort, let next = try? progress(), next.action == kind, next != actual {
                    record.affected = next.staged.map { Data($0.path.utf8) } + next.files.map { Data($0.utf8) }
                    try store.save(record,recordURL(store))
                    return "Another step needs review. Open Resolve & Continue."
                }
                throw GitFailure("Git stopped. Check hooks and the operation state. The original tip is preserved at "+backup)
            }
            let owner = try headRef()
            try requireState(owner.name == record.owner.name && (!abort || owner == record.owner),"Unexpected branch after operation. Inspect history.")
            record.finished = true
            try store.save(record,recordURL(store))
            return kind.rawValue+(abort ? " aborted · original tip restored" : " completed locally")
        }
    }
}
