import Foundation

/// A display-only alignment of adjacent deletions and insertions in a unified patch.
public struct SplitLine: Sendable, Equatable {
    public let left, right: String?
    public let changed:Bool

    public static func align(_ lines:[String]) -> [Self] {
        var rows = [Self](), removed = [String](), added = [String]()
        var inHunk = false
        func flush() {
            for i in 0..<max(removed.count,added.count) {
                rows.append(Self(left:i < removed.count ? removed[i] : nil,
                                 right:i < added.count ? added[i] : nil,changed:true))
            }
            removed.removeAll(keepingCapacity:true)
            added.removeAll(keepingCapacity:true)
        }
        for line in lines {
            if inHunk, line.first == "-" {
                if !added.isEmpty { flush() }
                removed.append(line)
            } else if inHunk, line.first == "+" { added.append(line) }
            else {
                flush()
                if line.hasPrefix("@@ ") { inHunk = true }
                let context = inHunk && line.first == " "
                rows.append(Self(left:line,right:context ? line : nil,changed:false))
            }
        }
        flush()
        return rows
    }
}
