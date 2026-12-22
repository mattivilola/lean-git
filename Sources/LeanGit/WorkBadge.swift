import SwiftUI
import GitCore

/// Uncommitted files and the distance to the upstream. Empty when clean and level.
struct WorkBadge: View {
    let badge: Overview?
    var files = true
    var tracking = true

    private var count: Int { files ? badge?.files ?? 0 : 0 }
    private var conflicts: Bool { files && badge?.conflicts == true }
    private var upstream: Tracking? { tracking ? badge?.tracking : nil }
    private var arrows: String {
        guard let upstream else { return "" }
        return [upstream.ahead > 0 ? "↑\(upstream.ahead)" : "",upstream.behind > 0 ? "↓\(upstream.behind)" : ""]
            .filter { !$0.isEmpty }.joined(separator:" ")
    }
    private var words: String {
        var parts = [String]()
        if count > 0 { parts.append("\(count) uncommitted "+(count == 1 ? "file" : "files")) }
        if conflicts { parts.append("conflicts") }
        if let upstream, !arrows.isEmpty {
            var distance = [String]()
            if upstream.ahead > 0 { distance.append("\(upstream.ahead) ahead") }
            if upstream.behind > 0 { distance.append("\(upstream.behind) behind") }
            parts.append(distance.joined(separator:", ")+(upstream.behind > 0 ? " " : " of ")+upstream.upstream)
        }
        return parts.joined(separator:", ")
    }

    var body: some View {
        if count > 0 || conflicts || !arrows.isEmpty {
            HStack(spacing:4) {
                if conflicts { Image(systemName:"exclamationmark.triangle").foregroundStyle(.orange) }
                if count > 0 { Text(count > 99 ? "99+" : String(count)).foregroundStyle(LeanBrand.accent) }
                if !arrows.isEmpty { Text(arrows).foregroundStyle(.secondary) }
            }.font(.caption.monospacedDigit()).fontWeight(.regular).fixedSize()
                .accessibilityElement(children:.ignore).accessibilityLabel(words)
                .help(words+(upstream?.gone == true ? ", upstream is gone" : ""))
        }
    }
}
