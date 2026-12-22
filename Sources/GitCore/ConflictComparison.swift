import Foundation

/// Display only. The editor always applies the literal bytes from ConflictBlock.
public struct ConflictLine: Sendable, Equatable {
    public let left, right: String?
    public var changed: Bool {
        guard let left, let right else { return true }
        return !left.utf8.elementsEqual(right.utf8)
    }

    /// Keep matching lines together even if one side inserted a line. Bound the
    /// quadratic difference work and fall back to positional rows for long blocks.
    public static func align(_ current:String,_ incoming:String) -> [ConflictLine]? {
        guard current.utf8.count + incoming.utf8.count <= 256 * 1024 else { return nil }
        func lines(_ value:String) -> [String] {
            var result = value.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline).map(String.init)
            if result.last == "" { result.removeLast() }
            return result
        }
        let a = lines(current), b = lines(incoming)
        guard max(a.count,b.count) <= 4000 else { return nil }
        var result = [ConflictLine]()
        var i = 0, j = 0
        func pair(until endA:Int,_ endB:Int) {
            while i < endA || j < endB {
                result.append(Self(left:i < endA ? a[i] : nil,right:j < endB ? b[j] : nil))
                if i < endA { i += 1 }
                if j < endB { j += 1 }
            }
        }
        if max(a.count,b.count) <= 400 {
            let delta = b.difference(from:a)
            let removed = Set(delta.removals.compactMap { if case let .remove(offset,_,_) = $0 { offset } else { nil as Int? } })
            let inserted = Set(delta.insertions.compactMap { if case let .insert(offset,_,_) = $0 { offset } else { nil as Int? } })
            while i < a.count && j < b.count {
                var old = i, new = j
                while removed.contains(old) { old += 1 }
                while inserted.contains(new) { new += 1 }
                pair(until:old,new)
                if i < a.count && j < b.count {
                    result.append(Self(left:a[i],right:b[j]))
                    i += 1
                    j += 1
                }
            }
        }
        pair(until:a.count,b.count)
        return result
    }
}
