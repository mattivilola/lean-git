import Foundation

/// A unified diff split into display lines once, with the file line numbers each row refers to.
public struct Patch: Sendable {
    public struct LineNumber: Sendable, Equatable {
        public let old, new: Int?
        public init(old:Int? = nil, new:Int? = nil) { self.old = old; self.new = new }
    }
    public let lines:[String]
    public let numbers:[LineNumber]
    /// Index of the first hunk header, or the line count when there is none.
    public let firstHunk:Int
    public var isEmpty:Bool { lines.isEmpty }
    public var count:Int { lines.count }

    public init() { lines = []; numbers = []; firstHunk = 0 }
    public init(_ text:String) {
        // Split bytes, not characters: Swift treats CRLF as one character and line indexes must match staging.
        let parts = text.utf8.split(separator:10,omittingEmptySubsequences:false)
        lines = parts.enumerated().map { i,part in
            let line = i < parts.count-1 && part.last == 13 ? part.dropLast() : part
            return line.count > 8192 ? String(decoding:line.prefix(8192),as:UTF8.self) + " … [line clipped]" : String(decoding:line,as:UTF8.self)
        }
        var numbers = [LineNumber]()
        numbers.reserveCapacity(lines.count)
        var first:Int?
        var old = 0, new = 0, oldLeft = 0, newLeft = 0
        for (i,line) in lines.enumerated() {
            let mark = line.utf8.first
            // Counts, not prefixes, end a hunk. A removed "-- x" looks like a file header.
            if oldLeft > 0 || newLeft > 0 {
                // diff.suppressBlankEmpty drops the space from blank context lines.
                if mark == 32 || (mark == nil && i < lines.count-1) {
                    numbers.append(LineNumber(old:old,new:new))
                    old += 1; new += 1; oldLeft -= 1; newLeft -= 1
                    continue
                }
                if mark == 45 {
                    numbers.append(LineNumber(old:old))
                    old += 1; oldLeft -= 1
                    continue
                }
                if mark == 43 {
                    numbers.append(LineNumber(new:new))
                    new += 1; newLeft -= 1
                    continue
                }
                if mark == 92 { numbers.append(LineNumber()); continue }
                oldLeft = 0; newLeft = 0
            }
            numbers.append(LineNumber())
            guard line.hasPrefix("@@ ") else { continue }
            if first == nil { first = i }
            let fields = line.split(separator:" ",maxSplits:3)
            guard fields.count == 4, fields[3].hasPrefix("@@"),
                  let before = Self.range(fields[1],"-"), let after = Self.range(fields[2],"+") else { continue }
            (old,oldLeft) = before
            (new,newLeft) = after
        }
        self.numbers = numbers
        firstHunk = first ?? lines.count
    }

    private static func range(_ field:Substring,_ sign:Character) -> (Int,Int)? {
        guard field.first == sign else { return nil }
        let values = field.dropFirst().split(separator:",",omittingEmptySubsequences:false)
        guard values.count <= 2, let start = Int(values[0]), let count = values.count == 2 ? Int(values[1]) : 1,
              (0...Int(Int32.max)).contains(start), (0...Int(Int32.max)).contains(count) else { return nil }
        return (start,count)
    }
}
