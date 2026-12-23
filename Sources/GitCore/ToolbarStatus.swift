import Foundation

/// Local tracking data only. Sync still verifies the remote before offering a write.
public enum SyncIndicator: Equatable, Sendable {
    case checking, untracked, missing, even, pull(Int), push(Int), diverged(incoming:Int, outgoing:Int)

    public init(_ badge: Overview?) {
        guard let badge else { self = .checking; return }
        guard let ref = badge.tracking else { self = .untracked; return }
        if ref.gone { self = .missing }
        else if ref.behind > 0 && ref.ahead > 0 { self = .diverged(incoming:ref.behind, outgoing:ref.ahead) }
        else if ref.behind > 0 { self = .pull(ref.behind) }
        else if ref.ahead > 0 { self = .push(ref.ahead) }
        else { self = .even }
    }

    public var hint: String {
        switch self {
        case .checking: "Checking local branch status"
        case .untracked: "No upstream configured. Review publishing this branch"
        case .missing: "Upstream is missing. Fetch to check remote branches"
        case .even: "Check the remote and fast-forward if clean and behind"
        case .pull(let n): "Fast-forward if clean · \(n) incoming " + (n == 1 ? "commit" : "commits")
        case .push(let n): "Review push · \(n) outgoing " + (n == 1 ? "commit" : "commits")
        case .diverged(let incoming, let outgoing): "Branches diverged · \(incoming) incoming, \(outgoing) outgoing. Compare before syncing"
        }
    }

    public static func count(_ value:Int) -> String { value > 99 ? "99+" : String(value) }
}
