import Foundation

/// A flattened outline keeps DisclosureGroup and menu work proportional to visible rows.
public struct BranchFolders: Sendable {
    public struct Row: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let depth: Int
        public let ref: Reference?
        public let count: Int
    }
    private let all: [Row]
    public init(_ refs: [Reference]) {
        var rows = [Row]()
        var counts = [String:Int]()
        for ref in refs {
            var key = ref.local ? "refs/heads" : "refs/remotes"
            for part in ref.short.split(separator:"/").dropLast() {
                key += "/" + part
                counts[key,default:0] += 1
            }
        }
        var seen = Set<String>()
        for ref in refs.sorted(by:{ $0.name < $1.name }) {
            var key = ref.local ? "refs/heads" : "refs/remotes"
            let parts = ref.short.split(separator:"/")
            for (depth, part) in parts.dropLast().enumerated() {
                key += "/" + part
                if seen.insert(key).inserted {
                    rows.append(Row(id:key,title:String(part),depth:depth,ref:nil,count:counts[key] ?? 0))
                }
            }
            rows.append(Row(id:ref.name,title:parts.last.map(String.init) ?? ref.short,
                            depth:max(parts.count-1,0),ref:ref,count:1))
        }
        all = rows
    }
    public func rows(expanded:Set<String>, query:String) -> [Row] {
        var result = [Row]()
        var blocked: Int?
        let matches = query.isEmpty ? nil : Set(all.compactMap { row -> String? in
            guard let ref = row.ref, ref.short.localizedCaseInsensitiveContains(query) else { return nil }
            return row.id
        })
        var ancestors = Set<String>()
        for match in matches ?? [] {
            var components = match.split(separator:"/")
            while components.count > 3 {
                components.removeLast()
                ancestors.insert(components.joined(separator:"/"))
            }
        }
        for row in all {
            if let matches {
                if matches.contains(row.id) || ancestors.contains(row.id) { result.append(row) }
            } else {
                if let blocked, row.depth > blocked { continue }
                blocked = row.ref == nil && !expanded.contains(row.id) ? row.depth : nil
                result.append(row)
            }
        }
        return result
    }
}
