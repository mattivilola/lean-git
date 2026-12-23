import Foundation

public struct MergePlan: Codable, Sendable {
    public let source, target, checkout: Reference
    public let remote: String
    let route: String
    public let incoming: Int
    public let files: [Change]
    public let tree: String
    public var publication: String { remote + "/" + target.short }
    public var updatesCurrent: Bool { checkout == target }
}

public struct Integration: Codable, Sendable {
    public let plan: MergePlan
    public let worktree: String
    // Absent in journals written before sparse integration.
    public let sparse: Bool?
    public var commit: String?
    public var phase: String
    public var canRetry: Bool { commit != nil && ["merged","publishing","verified"].contains(phase) }
}

extension Repository {
    func upstream(_ target:Reference) throws -> (String,String) {
        let config = try text(["for-each-ref","--format=%(upstream:remotename)%00%(upstream:remoteref)",target.name])
            .components(separatedBy:"\0")
        try requireState(config.count == 2 && config[1] == target.name && !config[0].isEmpty &&
                         config[0] != "." && !config[0].hasPrefix("-"),
                         "Set a same-name remote upstream for \(target.short) before merging.")
        let remote = config[0]
        let url = try action(["remote","get-url","--all",remote])
        let push = try action(["remote","get-url","--push","--all",remote])
        let mirror = try text(["config","get","--default=false","--type=bool","remote."+remote+".mirror"])
        try requireState(!url.isEmpty && !url.contains("\n") && url == push && mirror == "false",
                         "This remote mirrors refs, uses multiple URLs or has a different push destination. Use Git directly.")
        return (remote,identity(url))
    }

    private func remoteTip(_ plan:MergePlan) throws -> String {
        let (remote, route) = try upstream(plan.target)
        try requireState(remote == plan.remote && route == plan.route,"The destination changed. Review it again.")
        let fields = try action(["ls-remote","--exit-code","--refs","--",remote,plan.target.name]).split(separator:"\t")
        try requireState(fields.count == 2 && fields[1] == plan.target.name,"Cannot verify the exact remote branch.")
        return String(fields[0])
    }

    @discardableResult
    private func checkDestination(_ target:Reference, _ current:Reference) throws -> Position {
        let position = try ensureReady(current)
        if current == target {
            try requireState(try statusBytes().isEmpty,"Save or commit changes before merging into the current branch.")
        } else {
            try ensureFree(target)
        }
        return position
    }

    /// Fetch only after a deliberate preview request. No branch or worktree is changed here.
    public func prepareMerge(_ source:Reference, into target:Reference, progress:MergeProgress? = nil) throws -> MergePlan {
        progress?.begin(.compare)
        let store = try OperationStore(self)
        return try store.locked {
            try requireState(try pendingIntegration(store) == nil,"Review the pending integration first.")
            try requireState(source.local && target.local && source.name != target.name,"Choose two distinct local branches.")
            let current = try headRef()
            try checkDestination(target,current)
            let comparison = try compare(source,into:target)
            try requireState(comparison.count > 0,"Already integrated. Nothing to push.")
            let (remote,route) = try upstream(target)
            progress?.begin(.fetch)
            try action(["fetch","--no-tags","--no-write-fetch-head","--no-recurse-submodules","--no-prune","--refmap=","--",remote,target.name])
            progress?.begin(.preview)
            let output = try run(["merge-tree","--write-tree","--name-only","--no-messages","-z",target.oid,source.oid],
                                 acceptDiff:true,interactive:true)
            let fields = output.split(separator:0)
            guard fields.count == 1, let first = fields.first else {
                let paths = fields.dropFirst().prefix(6).map { String(decoding:$0,as:UTF8.self) }
                let detail = paths.isEmpty ? "Check missing history." : "Conflicts in "+paths.joined(separator:", ")+(fields.count > 7 ? " and more." : ".")
                throw GitFailure("No clean merge. "+detail+" Neither branch changed. Open \(target.short) and right-click \(source.short) to merge locally. Resolve, then review the push separately.")
            }
            let tree = String(decoding:first,as:UTF8.self)
            try requireState(tree.count == source.oid.count && tree.allSatisfy(\.isHexDigit),"No clean merge result.")
            let plan = MergePlan(source:source,target:target,checkout:current,remote:remote,route:route,
                                 incoming:comparison.count,files:try changes(from:target.oid,to:tree),tree:tree)
            progress?.begin(.confirmPreview)
            try requireState(try remoteTip(plan) == target.oid,
                             "Local \(target.short) and \(plan.publication) differ. Reconcile them first to avoid publishing unrelated commits.")
            try validate([source,target])
            return plan
        }
    }

    public func pendingIntegration() throws -> Integration? {
        try pendingIntegration(OperationStore(self))
    }
    func pendingIntegration(_ store:OperationStore) throws -> Integration? {
        let item: Integration? = try store.load(store.merge)
        return item?.phase == "finished" ? nil : item
    }

    public func integrate(_ plan:MergePlan, progress:MergeProgress? = nil) throws -> String {
        progress?.begin(.recheck)
        let store = try OperationStore(self)
        return try store.locked {
            try requireState(try pendingIntegration(store) == nil,"Review the pending integration first.")
            try requireState(try remoteTip(plan) == plan.target.oid,"Remote changed. Refresh the comparison.")
            let common = try checkDestination(plan.target,plan.checkout).paths[1]
            try validate([plan.source,plan.target])
            let sparse = !plan.updatesCurrent && (try? sparseCandidate(plan.tree,common:common)) == true
            // Detached integration avoids taking ownership of a user's branch in a temporary worktree.
            let folder = store.checkout.appending(path:"merge-"+UUID().uuidString).path
            let temp = plan.updatesCurrent ? self : Repository(folder)
            var item = Integration(plan:plan,worktree:temp.path,sparse:sparse,phase:"preparing")
            try store.save(item,store.merge)
            if !plan.updatesCurrent {
                progress?.begin(sparse ? .sparseCheckout : .checkout)
                let options = sparse ? ["--no-checkout"] : []
                try action(["worktree","add","--detach"] + options + ["--",folder,plan.target.oid])
                if sparse { try temp.initializeSparseIntegration(common:common,target:plan.target.oid) }
            }
            try checkDestination(plan.target,plan.checkout)
            try temp.ensureReady()
            try requireState(try temp.text(["rev-parse","HEAD"]) == plan.target.oid,"Integration checkout changed.")
            try requireState(try temp.statusBytes().isEmpty,"The integration checkout has local edits.")
            try validate([plan.source,plan.target])
            progress?.begin(.merge)
            item.phase = "merging"
            try store.save(item,store.merge)
            if sparse {
                try requireState(try temp.permitsSparseIntegration(common:common),
                                 "Git settings changed. Inspect Recovery before merging.")
            }
            try temp.action((sparse ? Self.sparseOptions : []) + ["merge","--no-ff","--no-autostash","--no-overwrite-ignore","--no-edit",
                             "-m","Merge branch '\(plan.source.short)' into \(plan.target.short)",plan.source.oid])
            progress?.begin(.validate)
            let id = try temp.text(["rev-parse","HEAD"])
            let record = try temp.text(["show","-s","--format=%P %T",id])
            try requireState(record == "\(plan.target.oid) \(plan.source.oid) \(plan.tree)",
                             "Merge result differs from the preview. Nothing was pushed. Inspect the worktree.")
            try temp.ensureReady()
            try requireState(try temp.statusBytes().isEmpty,"A hook left changes. Inspect the merge before publishing.")
            item.commit = id
            item.phase = "verified locally"
            try store.save(item,store.merge)
            if !plan.updatesCurrent {
                try checkDestination(plan.target,plan.checkout)
                try validate([plan.source,plan.target])
                try action(["update-ref","-m","Lean Git merge \(plan.source.short)",plan.target.name,id,plan.target.oid])
            }
            item.phase = "merged"
            try store.save(item,store.merge)
            return try publish(item,store:store,progress:progress)
        }
    }

    public func retryPush(progress:MergeProgress? = nil) throws -> String {
        let store = try OperationStore(self)
        return try store.locked {
            guard let item = try pendingIntegration(store), item.canRetry else { throw GitFailure("No verified pending push.") }
            return try publish(item,store:store,progress:progress)
        }
    }

    private func publish(_ pending:Integration, store:OperationStore, progress:MergeProgress?) throws -> String {
        progress?.begin(.checkRemote)
        var item = pending
        let plan = item.plan
        guard let id = item.commit else { throw GitFailure("Missing merge result.") }
        let remote = try remoteTip(plan)
        if remote != id {
            try requireState(remote == plan.target.oid && item.phase != "verified","Remote moved. No push was attempted.")
            try validate([plan.source,Reference(name:plan.target.name,oid:id)])
            try verifyOwner(plan.updatesCurrent ? Reference(name:plan.target.name,oid:id) : plan.checkout)
            try requireState(try text(["show","-s","--format=%P %T",id]) == "\(plan.target.oid) \(plan.source.oid) \(plan.tree)",
                             "The saved result differs from the reviewed merge.")
            item.phase = "publishing"
            try store.save(item,store.merge)
            progress?.begin(.push)
            do {
                try action(["push","--no-follow-tags","--recurse-submodules=no","--",plan.remote,id+":"+plan.target.name])
            } catch {
                progress?.begin(.verifyRemote)
                guard (try? remoteTip(plan)) == id else {
                    throw GitFailure("Merged locally. Push failed or could not be verified. Check the remote before retrying.")
                }
            }
        }
        progress?.begin(.verifyRemote)
        try requireState(try remoteTip(plan) == id,"Merged locally. Could not confirm the remote result.")
        item.phase = "verified"
        try store.save(item,store.merge)
        if !plan.updatesCurrent { progress?.begin(.cleanup) }
        try cleanIntegration(item,store:store)
        item.phase = "finished"
        try store.save(item,store.merge)
        return "Merged and pushed \(plan.publication) · \(id.prefix(9))"
    }

    private func cleanIntegration(_ item:Integration,store:OperationStore) throws {
        guard !item.plan.updatesCurrent else { return }
        let temp = Repository(item.worktree)
        let location = URL(filePath:temp.path)
        try requireState(location.deletingLastPathComponent().standardizedFileURL.path == store.checkout.standardizedFileURL.path &&
                         location.lastPathComponent.hasPrefix("merge-"),"Unrecognized worktree. Cleanup stopped.")
        guard let owned = try worktrees().first(where: { $0.path == temp.path }) else { return }
        try temp.ensureReady()
        try requireState(owned.branch == nil && (owned.oid == item.commit || owned.oid == item.plan.target.oid),
                         "The integration worktree changed. It has been preserved.")
        try requireState(try temp.statusBytes(includeIgnored:true).isEmpty,"The integration worktree contains files. It has been preserved.")
        try action(["worktree","remove","--",temp.path])
    }

    /// An explicit dismissal never resets refs, erases files or repeats an interrupted operation.
    public func leaveIntegrationForManualRecovery() throws {
        let store = try OperationStore(self)
        try store.locked {
            guard var item = try pendingIntegration(store) else { return }
            if item.commit == nil { try? cleanIntegration(item,store:store) }
            item.phase = "manual"
            try store.save(item,store.checkout.appending(path:UUID().uuidString+".json"))
            item.phase = "finished"
            try store.save(item,store.merge)
        }
    }
}
