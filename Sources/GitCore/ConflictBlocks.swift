import Foundation

/// UTF-16 ranges match NSTextView. Replace just the selected span, leaving all other edits intact.
public struct ConflictBlock: Sendable {
    public enum Choice: Sendable { case current, incoming, both }
    public let range: NSRange
    public let current, incoming: String
    public let ancestor: String?

    public func replacement(_ choice: Choice) -> String {
        switch choice {
        case .current: current
        case .incoming: incoming
        case .both: current + incoming
        }
    }

    private static let markers = try! NSRegularExpression(
        pattern: #"(?m)^(<{7,}|>{7,}|\|{7,}|={7,})([^\r\n]*)(?:\r\n|\n|\z)"#)

    /// Nil means a partial, nested or ambiguous marker set. Never offer a partial parse.
    public static func parse(_ text: String) -> [ConflictBlock]? {
        let input = text as NSString
        let matches = markers.matches(in:text,range:NSRange(location:0,length:input.length))
        var blocks = [ConflictBlock]()
        var start, base, divider: NSRange?
        var width = 0
        func between(_ a:NSRange,_ b:NSRange) -> String {
            input.substring(with:NSRange(location:NSMaxRange(a),length:b.location-NSMaxRange(a)))
        }
        for match in matches {
            let mark = match.range(at:1)
            let label = match.range(at:2)
            let kind = input.character(at:mark.location)
            guard (mark.location == 0 || input.character(at:mark.location-1) == 10),
                  label.length == 0 || (kind != 61 && input.character(at:label.location) == 32),
                  start == nil || mark.length == width else { return nil }
            switch kind {
            case 60 where start == nil: // <
                start = match.range
                width = mark.length
            case 124 where start != nil && base == nil && divider == nil: // |
                base = match.range
            case 61 where start != nil && divider == nil: // =
                divider = match.range
            case 62: // >
                guard let beginning = start, let middle = divider else { return nil }
                let span = NSRange(location:beginning.location,length:NSMaxRange(match.range)-beginning.location)
                blocks.append(ConflictBlock(range:span,current:between(beginning,base ?? middle),
                    incoming:between(middle,match.range),ancestor:base.map { between($0,middle) }))
                start = nil
                base = nil
                divider = nil
            default: return nil
            }
        }
        return start == nil ? blocks : nil
    }
}
