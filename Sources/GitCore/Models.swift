import Foundation

public struct Reference: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let oid: String
    public var id: String { name }
    public var short: String { String(name.split(separator: "/", maxSplits: 2).last ?? "") }
    public var local: Bool { name.hasPrefix("refs/heads/") }
    public var remote: Bool { name.hasPrefix("refs/remotes/") }
    public var tag: Bool { name.hasPrefix("refs/tags/") }
    public func matches(_ query:String) -> Bool { short.localizedCaseInsensitiveContains(query) }
    public init(name: String, oid: String) { self.name = name; self.oid = oid }
}

public struct Checkout: Sendable, Hashable, Identifiable {
    public let path: String
    public let branch: String?
    public let oid: String
    public var id: String { path }
    public var label: String { branch.map { String($0.dropFirst(11)) } ?? "Detached · " + oid.prefix(8) }
}

public struct Commit: Identifiable, Sendable, Hashable {
    public let id: String
    public let parents: [String]
    public let author: String
    public let date: Date
    public let subject: String

    public static func parse(_ data: Data) throws -> [Commit] {
        let f = data.split(separator: 0, omittingEmptySubsequences: false)
        guard f.count % 5 == 1, f.last?.isEmpty == true else { throw GitFailure("Incomplete history response.") }
        func field(_ i: Int) -> String { String(decoding: f[i], as: UTF8.self) }
        return try stride(from: 0, to: f.count-1, by: 5).map { i in
            try Task.checkCancellation()
            return Commit(id: field(i), parents: field(i+1).split(separator: " ").map(String.init), author: field(i+2),
                          date: Date(timeIntervalSince1970: Double(field(i+3)) ?? 0), subject: field(i+4))
        }
    }

    /// Stable reorder that never lists a parent above a loaded child. Iterative: skewed chains can be long.
    static func childrenFirst(_ commits: [Commit]) throws -> [Commit] {
        let rows = Dictionary(commits.enumerated().map { ($1.id,$0) }, uniquingKeysWith: { first,_ in first })
        var children = [[Int]](repeating: [], count: commits.count)
        for (i,commit) in commits.enumerated() {
            for parent in commit.parents { if let row = rows[parent] { children[row].append(i) } }
        }
        var next = [Int](repeating: 0, count: commits.count)
        var emitted = [Bool](repeating: false, count: commits.count)
        var result = [Commit](), stack = [Int]()
        result.reserveCapacity(commits.count)
        for start in commits.indices {
            try Task.checkCancellation()
            stack.append(start)
            while let i = stack.last {
                if !emitted[i] && next[i] < children[i].count {
                    stack.append(children[i][next[i]])
                    next[i] += 1
                } else {
                    stack.removeLast()
                    if !emitted[i] { emitted[i] = true; result.append(commits[i]) }
                }
            }
        }
        return result
    }
}

public struct Change: Codable, Hashable, Identifiable, Sendable {
    public let status: String
    public let path: String
    public var id: Data { Data(path.utf8) }
    public static func parse(_ data: Data) throws -> [Change] {
        let f = data.split(separator: 0)
        guard f.count.isMultiple(of: 2) else { throw GitFailure("Incomplete file list.") }
        return try stride(from: 0, to: f.count, by: 2).map { i in
            guard let name = String(data: f[i+1], encoding: .utf8) else { throw GitFailure("A path is not representable as UTF-8.") }
            return Change(status: String(decoding: f[i], as: UTF8.self), path: name)
        }
    }
}

public struct Comparison: Sendable {
    public let source, target: Reference
    public let base: String
    public let count: Int
    public let incoming: [Commit]
    public let files: [Change]
    public func outdated(in refs: [Reference]) -> Bool {
        !refs.contains(source) || !refs.contains(target)
    }
}

public struct Snapshot: Sendable {
    /// Preserved by value copies and cache hits. A new graph needs a fresh table even with the same row count.
    public let generation = UUID()
    private let byName: [String: Reference]
    public func branch(named name:String) -> Reference? { byName[name] }
    /// Restore a local pair only for the same checkout branch and still-existing refs.
    public func branchPair(saved:[String], preferredTarget:String?) -> (String,String) {
        if saved.count == 3, saved[0] == current.branch, saved[1] != saved[2],
           byName[saved[1]]?.local == true, byName[saved[2]]?.local == true {
            return (saved[1],saved[2])
        }
        let source = current.branch ?? branches.first(where: \.local)?.name ?? ""
        let choices = [preferredTarget ?? "", "refs/heads/master","refs/heads/main","refs/heads/staging"]
        let target = choices.first { $0 != source && byName[$0] != nil }
            ?? branches.first { $0.local && $0.name != source }?.name ?? ""
        return (source,target)
    }
    public func reviewTarget(for source:Reference, remembered:String?) -> Reference? {
        guard source.local || source.remote else { return nil }
        if let remembered, let target = byName[remembered], target != source { return target }
        guard let currentName = current.branch, let target = byName[currentName],
              target.oid == current.oid, target != source else { return nil }
        return target
    }
    public let current: Checkout
    public let trees: [Checkout]
    public let refs: [Reference]
    public let commits: [Commit]
    public let lanes: [Lane]
    public let locals, remotes: BranchFolders
    public let branches, tags: [Reference]
    public let localCount: Int
    public let labels: [String: [Reference]]
    let requested:Int
    init(current: Checkout, trees: [Checkout], refs: [Reference], commits: [Commit], requested:Int = 300) {
        self.requested = requested
        self.current = current
        self.trees = trees
        self.refs = refs
        self.commits = commits
        let local = refs.filter(\.local), remote = refs.filter(\.remote)
        branches = local + remote
        byName = Dictionary(branches.map { ($0.name,$0) }, uniquingKeysWith: { first,_ in first })
        localCount = local.count
        locals = BranchFolders(local)
        remotes = BranchFolders(remote)
        tags = refs.filter(\.tag)
        labels = Dictionary(grouping: refs, by: \.oid)
        lanes = Lane.layout(commits)
    }

    /// Indexes of the commits matching a history search.
    public func search(_ query:String) throws -> [Int] {
        guard !query.isEmpty else { return Array(commits.indices) }
        var result = [Int]()
        for (i,c) in commits.enumerated() {
            if i.isMultiple(of:256) { try Task.checkCancellation() }
            if c.subject.localizedCaseInsensitiveContains(query) || c.author.localizedCaseInsensitiveContains(query)
                || c.id.hasPrefix(query) { result.append(i) }
        }
        return result
    }

    public func filterBranches(_ query:String) throws -> BranchMatches {
        try Task.checkCancellation()
        let local = locals.rows(expanded:[],query:query)
        try Task.checkCancellation()
        let remote = remotes.rows(expanded:[],query:query)
        try Task.checkCancellation()
        return BranchMatches(generation:generation,query:query,locals:local,remotes:remote,
                             tags:query.isEmpty ? tags : tags.filter { $0.matches(query) })
    }
}

public struct BranchMatches: Sendable {
    public let generation:UUID
    public let query:String
    public let locals, remotes:[BranchFolders.Row]
    public let tags:[Reference]
}

/// Each row carries the entering and leaving segments to avoid restarting the graph while scrolling.
public struct Lane: Sendable {
    public struct Edge: Sendable {
        public let from, to, color: Int
    }
    public let column, color: Int
    public let incoming: Bool
    public let through, outgoing: [Edge]

    public static func layout(_ commits: [Commit]) -> [Lane] {
        var pending: [(id: String, color: Int)] = []
        var next = 0
        return commits.map { commit in
            let index = pending.firstIndex { $0.id == commit.id }
            let x = index ?? pending.count
            let color = index.map { pending[$0].color } ?? next
            if index == nil { next += 1 }
            let before = pending
            if let index { pending.remove(at: index) }
            var links: [Edge] = []
            for (offset, p) in commit.parents.enumerated() {
                let col: Int
                if let found = pending.firstIndex(where: { $0.id == p }) {
                    col = found
                } else {
                    col = min(x+offset,pending.count)
                    pending.insert((p, offset == 0 ? color : next), at: col)
                    if offset > 0 { next += 1 }
                }
                links.append(Edge(from: x, to: col, color: pending[col].color))
            }
            let positions = Dictionary(uniqueKeysWithValues: pending.enumerated().map { ($1.id, $0) })
            let continuing: [Edge] = before.enumerated().compactMap { i, item in
                guard let to = positions[item.id] else { return nil }
                return Edge(from: i, to: to, color: item.color)
            }
            let outgoing = zip(commit.parents,links).map { parent, edge in
                Edge(from: x, to: positions[parent] ?? edge.to, color: edge.color)
            }
            return Lane(column: x, color: color, incoming: index != nil, through: continuing, outgoing: outgoing)
        }
    }
}
