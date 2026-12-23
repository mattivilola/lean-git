import Foundation

/// A review follows a source tip into a named destination. New destination commits alone
/// should not reopen every review. Merge confirmation always validates both exact tips.
public struct ReviewLedger: Codable, Sendable {
    public enum State: String, Sendable { case new = "New", changed = "Updated", reviewed = "Reviewed" }
    private var marks = [String:String]()
    private var order = [String]()
    public init() {}

    private func key(_ source:Reference,_ target:Reference) -> String {
        Data((target.name+"\0"+source.name).utf8).base64EncodedString()
    }

    public func state(_ source:Reference, into target:Reference) -> State {
        guard let old = marks[key(source,target)] else { return .new }
        return old == source.oid ? .reviewed : .changed
    }

    public mutating func record(_ review:Comparison, reviewed:Bool) {
        let id = key(review.source,review.target)
        order.removeAll { $0 == id }
        marks[id] = reviewed ? review.source.oid : nil
        if reviewed { order.append(id) }
        while order.count > 1024 { marks[order.removeFirst()] = nil }
    }
}

public struct InboxBranch: Identifiable, Sendable {
    public let source: Reference
    public var id: String { source.name }
    public let subject: String
    public let date: Date
    public let linked: Bool
    public var agent:Bool {
        let name = source.remote ? source.short.split(separator:"/",maxSplits:1).dropFirst().first.map(String.init) ?? "" : source.short
        return linked || ["agent/","agents/","codex/","claude/","co/"].contains { name.hasPrefix($0) }
    }
}

extension Repository {
    /// One reachability walk for the entire inbox, independent of the graph's display limit.
    /// No network calls, checkout changes or per-branch Git subprocesses.
    public func inbox(into target:Reference, trees:[Checkout]) throws -> [InboxBranch] {
        try requireState(isObjectID(target.oid) && (target.local || target.remote),"Choose a destination branch.")
        let rows = try text(["for-each-ref","--no-merged="+target.oid,"--sort=-committerdate",
                             "--format=%(refname)%00%(objectname)%00%(symref)%00%(committerdate:unix)%00%(subject)",
                             "refs/heads","refs/remotes"])
        let linked = Set(trees.filter { $0.path != path }.compactMap(\.branch))
        var items = [InboxBranch]()
        var locals = Set<Reference>()
        for row in rows.split(separator:"\n") {
            try Task.checkCancellation()
            let fields = row.split(separator:"\0",maxSplits:4,omittingEmptySubsequences:false)
            guard fields.count == 5, fields[2].isEmpty,
                  let time = Double(fields[3]) else { continue }
            let source = Reference(name:String(fields[0]),oid:String(fields[1]))
            guard source.name != target.name else { continue }
            if source.local { locals.insert(source) }
            items.append(InboxBranch(source:source,subject:String(fields[4]),date:Date(timeIntervalSince1970:time),
                                     linked:linked.contains(source.name)))
        }
        try validate([target])
        return items.filter { item in
            let short = item.source.short
            guard item.source.remote, let split = short.firstIndex(of:"/") else { return true }
            let name = "refs/heads" + short[split...]
            return !locals.contains(Reference(name:name,oid:item.source.oid))
        }
    }
}

/// Keep just the visible source tips, in inbox order. A changed tip must be
/// rediscovered through the inbox instead of silently replacing a queued review.
public struct ReviewQueue: Sendable {
    private let target:Reference
    private let sources:[Reference]
    public init(target:Reference, sources:[Reference]) {
        self.target = target
        self.sources = sources
    }
    public func next(after review:Comparison, marks:ReviewLedger, in graph:Snapshot) -> Reference? {
        guard target == review.target, graph.branch(named:target.name) == target,
              let index = sources.firstIndex(of:review.source) else { return nil }
        for offset in 1..<sources.count {
            let item = sources[(index+offset) % sources.count]
            if graph.branch(named:item.name) == item, marks.state(item,into:target) != .reviewed { return item }
        }
        return nil
    }
}
