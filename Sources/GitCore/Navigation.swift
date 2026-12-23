import Foundation

public enum SidebarSection: String, CaseIterable, Sendable {
    case local = "Local", worktrees = "Worktrees", remotes = "Remotes", tags = "Tags"
}

/// A missing or newer section should never make an existing repository inaccessible.
public struct SidebarLayout: Equatable, Sendable {
    public private(set) var order: [SidebarSection]
    public var open: Set<SidebarSection>
    public init(order: [String] = [], open: [String]? = nil) {
        var seen = Set<SidebarSection>()
        self.order = (order.compactMap(SidebarSection.init(rawValue:)) + SidebarSection.allCases)
            .filter { seen.insert($0).inserted }
        self.open = Set(open?.compactMap(SidebarSection.init(rawValue:)) ?? [.local, .worktrees])
    }

    public init(checkout:String, defaults:UserDefaults = .standard) {
        self.init(order:defaults.stringArray(forKey:"sectionOrder."+checkout) ?? [],
                  open:defaults.stringArray(forKey:"openSections."+checkout))
    }

    public func save(checkout:String, defaults:UserDefaults = .standard) {
        defaults.set(order.map(\.rawValue),forKey:"sectionOrder."+checkout)
        defaults.set(open.map(\.rawValue),forKey:"openSections."+checkout)
    }

    /// Dropping on a header moves the dragged section into that header's position.
    public mutating func move(_ source: SidebarSection, onto target: SidebarSection) {
        guard source != target, let from = order.firstIndex(of: source),
              let to = order.firstIndex(of: target) else { return }
        order.insert(order.remove(at: from), at: to)
    }
}

public struct TipLabel: Equatable, Sendable {
    public let name: String
    public let symbols: [String]
    public let distance: String
    public let extra: Int
    public let description: String
}

extension Tracking {
    public var arrows: String {
        guard !gone else { return "" }
        return [ahead > 0 ? "↑\(ahead)" : "", behind > 0 ? "↓\(behind)" : ""]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

extension Snapshot {
    public func upstream(_ tracking: Tracking?) -> Reference? {
        guard let tracking, !tracking.gone, current.branch != nil else { return nil }
        return branch(named:"refs/remotes/"+tracking.upstream) ?? branch(named:"refs/heads/"+tracking.upstream)
    }

    /// A busy agent tip can carry many labels. Keep the active tracking pair visible.
    public func tipLabel(_ oid: String, tracking: Tracking?) -> TipLabel? {
        let head = current.oid == oid
        let refs = labels[oid] ?? []
        guard head || !refs.isEmpty else { return nil }
        let tracked = upstream(tracking)
        let remoteTip = tracked?.oid == oid
        let primary = head ? current.branch.flatMap(branch(named:)) :
            remoteTip ? tracked : refs.first(where: \.local) ?? refs.first
        let name = head ? current.label : primary?.short ?? ""
        var symbols = [String]()
        var shown = Set<String>()
        if let primary { shown.insert(primary.name) }
        if head { symbols.append("checkmark") }
        if primary?.local == true { symbols.append("laptopcomputer") }
        if primary?.remote == true { symbols.append("cloud") }
        if primary?.tag == true { symbols.append("tag") }
        if primary?.local == true {
            let pair = head ? (remoteTip ? tracked : nil) : refs.first {
                $0.remote && $0.short.split(separator:"/",maxSplits:1).last.map(String.init) == name
            }
            if let pair, pair.remote {
                symbols.append("cloud")
                shown.insert(pair.name)
            }
        }
        let distance = head ? tracking?.arrows ?? "" :
            remoteTip && (tracking?.behind ?? 0) > 0 ? "+\(tracking?.behind ?? 0)" : ""
        let extra = refs.filter { !shown.contains($0.name) }.count
        let description = ([head ? "HEAD " + current.label : "", distance] + refs.map(\.name))
            .filter { !$0.isEmpty }.joined(separator:", ")
        return TipLabel(name:name, symbols:symbols, distance:distance, extra:extra, description:description)
    }
}
