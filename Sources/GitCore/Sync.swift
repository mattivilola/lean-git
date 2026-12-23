import Foundation

public struct SyncPlan: Sendable {
    public let branch: Reference
    public let remote: String
    public let remoteOID: String?
    public let incoming, outgoing: Int
    public let subjects: [String]
    public let firstPush: Bool
    public let pullBlockedByEdits: Bool
    let route: String
    public var destination:String { remote+"/"+branch.short }
}

public enum SyncResult: Sendable {
    case fastForwarded(String)
    case review(SyncPlan)
}

extension Repository {
    private func syncDestination(_ branch:Reference) throws -> (remote:String,route:String,first:Bool) {
        let config = try text(["for-each-ref","--format=%(upstream:remotename)%00%(upstream:remoteref)",branch.name])
        if config != "\0" {
            let (remote,route) = try upstream(branch)
            return (remote,route,false)
        }
        let remote = "origin"
        let url = try action(["remote","get-url","--all",remote])
        let push = try action(["remote","get-url","--push","--all",remote])
        let mirror = try text(["config","get","--default=false","--type=bool","remote.origin.mirror"])
        try requireState(!url.isEmpty && !url.contains("\n") && url == push && mirror == "false",
                         "Set a single safe origin or configure a same-name upstream.")
        return (remote,identity(url),true)
    }

    private func serverTip(_ name:String,_ remote:String) throws -> String? {
        let result = try action(["ls-remote","--refs","--",remote,name])
        if result.isEmpty { return nil }
        let fields = result.split(separator:"\t")
        try requireState(fields.count == 2 && fields[1] == name,"Could not verify the remote branch.")
        return String(fields[0])
    }

    public func fetch(_ branch:Reference) throws -> String {
        try withReadyCheckout(branch) { _ in
            let destination = try syncDestination(branch)
            try action(["fetch","--no-tags","--no-write-fetch-head","--no-prune","--no-recurse-submodules","--refmap=","--",
                        destination.remote,"refs/heads/*:refs/remotes/"+destination.remote+"/*"])
            return "Fetched branches from "+destination.remote
        }
    }

    public func prepareSync(_ branch:Reference) throws -> SyncPlan {
        try withReadyCheckout(branch) { _ in
            let (remote,route,first) = try syncDestination(branch)
            let tip = try serverTip(branch.name,remote)
            try requireState(tip != nil || first,"The upstream disappeared. Check the remote before recreating a branch.")
            var incoming = 0, outgoing = 0
            var range = [branch.oid,"--not","--remotes="+remote]
            if let tip {
                try action(["fetch","--no-tags","--no-write-fetch-head","--no-recurse-submodules","--no-prune","--refmap=","--",
                            remote,branch.name+":refs/remotes/"+remote+"/"+branch.short])
                let fetched = try text(["rev-parse","--verify","refs/remotes/"+remote+"/"+branch.short])
                try requireState(fetched == tip,"The remote changed during fetch. Review it again.")
                incoming = Int(try text(["rev-list","--count",branch.oid+".."+tip,"--"])) ?? -1
                outgoing = Int(try text(["rev-list","--count",tip+".."+branch.oid,"--"])) ?? -1
                range = [incoming > 0 ? branch.oid+".."+tip : tip+".."+branch.oid]
            } else {
                outgoing = Int(try text(["rev-list","--count"]+range+["--"])) ?? -1
            }
            try requireState(incoming >= 0 && outgoing >= 0,"Cannot count this history.")
            let subjects = try text(["log","--no-notes","--format=%h %s","-n","50"] + range + ["--"])
                .split(separator:"\n").map(String.init)
            let blocked = try incoming > 0 && outgoing == 0 && !statusBytes().isEmpty
            try verifyOwner(branch)
            return SyncPlan(branch:branch,remote:remote,remoteOID:tip,incoming:incoming,outgoing:outgoing,
                            subjects:subjects,firstPush:first,pullBlockedByEdits:blocked,route:route)
        }
    }

    /// Only an explicit Sync can skip review, and only for an existing upstream.
    /// sync rechecks the checkout, destination, server tip and local edits before writing.
    public func syncCurrent(_ branch:Reference) throws -> SyncResult {
        let plan = try prepareSync(branch)
        guard !plan.firstPush, plan.incoming > 0, plan.outgoing == 0,
              plan.remoteOID != nil, !plan.pullBlockedByEdits else { return .review(plan) }
        return .fastForwarded(try sync(plan))
    }

    public func sync(_ plan:SyncPlan) throws -> String {
        let branch = plan.branch
        return try withReadyCheckout(branch) { _ in
            let (remote,route,first) = try syncDestination(branch)
            try requireState(remote == plan.remote && route == plan.route && first == plan.firstPush,
                             "Destination changed. Review it again.")
            try requireState(try serverTip(branch.name,remote) == plan.remoteOID,"Remote changed. Fetch and compare again.")
            try verifyOwner(branch)
            if plan.incoming > 0, let tip = plan.remoteOID {
                try requireState(plan.outgoing == 0,"Branches diverged. Compare them before merging.")
                try requireState(try statusBytes().isEmpty,"Review local changes before pulling.")
                try action(["merge","--ff-only","--no-overwrite-ignore","--no-autostash","--no-edit",tip])
                try verifyOwner(Reference(name:branch.name,oid:tip))
                return "Fast-forwarded "+branch.short+" · "+String(tip.prefix(9))
            }
            try requireState(plan.outgoing > 0 || plan.remoteOID == nil || first,"Already synchronized.")
            if plan.remoteOID != branch.oid {
                do {
                    try action(["push","--no-follow-tags","--recurse-submodules=no","--",remote,branch.oid+":"+branch.name])
                } catch {
                    guard (try? serverTip(branch.name,remote)) == branch.oid else {
                        throw GitFailure("Push failed or could not be verified. Fetch and compare before retrying.")
                    }
                }
            }
            try requireState(try serverTip(branch.name,remote) == branch.oid,"Check the remote before retrying. Push outcome uncertain.")
            if first {
                try verifyOwner(branch)
                do { try action(["branch","--set-upstream-to=refs/remotes/"+plan.destination,"--",branch.short]) }
                catch { throw GitFailure("Remote verified. Set the upstream manually for "+branch.short+".") }
            }
            return "Verified "+plan.destination+" · "+String(branch.oid.prefix(9))
        }
    }

    public func createBranch(_ name:String, from branch:Reference) throws -> Reference {
        try withReadyCheckout(branch) { _ in
            try requireState(!name.hasPrefix("-") && !name.isEmpty && !name.utf8.contains(0),"Choose a branch name.")
            let validated = try text(["check-ref-format","--branch",name])
            try requireState(validated == name,"Enter a literal branch name.")
            let ref = Reference(name:"refs/heads/"+name,oid:branch.oid)
            try action(["branch","--no-track","--",name,branch.oid])
            try validate([ref])
            return ref
        }
    }
}
