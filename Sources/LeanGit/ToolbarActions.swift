import SwiftUI
import GitCore

enum RemoteActivity { case fetch, sync }

/// Keep counts in the button hit area and provide the full values to VoiceOver.
struct ToolbarActions: View {
    let tab: Session
    let branch: Reference

    private var badge: Overview? { tab.working.badge }
    private var sync: SyncIndicator { SyncIndicator(badge) }
    private var changesHint: String {
        guard let badge, badge.files > 0 else { return "Changes and commit" }
        return "\(badge.files) changed " + (badge.files == 1 ? "file" : "files") + (badge.conflicts ? " · Conflicts to resolve" : "")
    }
    private var fetchHint: String {
        if tab.remoteActivity == .fetch { return "Fetching remote branches…" }
        if tab.recentFetchBranch == branch.name { return "Fetched in the last 15 minutes. Fetch again" }
        return "Fetch remote branches · No recent fetch in this tab for this branch"
    }
    private var syncHint: String {
        if tab.remoteActivity == .sync { return "Checking the remote…" }
        if case .pull = sync, let badge, badge.files > 0 {
            return "Check upstream and review local changes before pulling"
        }
        return sync.hint + (badge?.tracking.map { " · "+$0.upstream } ?? "")
    }

    var body: some View {
        Button { tab.openChanges() } label: {
            HStack(spacing:3) {
                if let badge, badge.files > 0 {
                    counted(badge.conflicts ? "exclamationmark.triangle.fill" : "square.and.pencil", badge.files)
                        .foregroundStyle(badge.conflicts ? Color.orange : LeanBrand.accent)
                } else { Image(systemName:"square.and.pencil") }
            }
        }.accessibilityLabel("Changes").accessibilityValue(changesHint).help(changesHint+" ⇧⌘G")
        Button("Branch",systemImage:"arrow.triangle.branch") { tab.present(.create(branch)) }.help("New branch ⇧⌘B")
        Button { tab.fetchCurrent() } label: {
            Image(systemName:"arrow.down.circle")
                .symbolEffect(.pulse,options:.repeat(.continuous),isActive:tab.remoteActivity == .fetch)
                .overlay(alignment:.topTrailing) {
                    if badge?.tracking != nil && tab.recentFetchBranch != branch.name && tab.remoteActivity != .fetch {
                        Circle().fill(LeanBrand.accent).frame(width:6,height:6).offset(x:2,y:-1)
                    }
                }
        }.accessibilityLabel("Fetch").accessibilityValue(fetchHint).help(fetchHint+" ⇧⌘F")
        Button { tab.syncCurrent() } label: {
            HStack(spacing:4) {
                switch sync {
                case .pull(let n): counted("arrow.down",n).foregroundStyle(LeanBrand.accent)
                case .push(let n): counted("arrow.up",n).foregroundStyle(LeanBrand.accent)
                case .diverged(let incoming,let outgoing):
                    counted("arrow.down",incoming).foregroundStyle(.orange)
                    counted("arrow.up",outgoing).foregroundStyle(.orange)
                case .missing: Image(systemName:"exclamationmark.icloud").foregroundStyle(.orange)
                case .checking, .untracked, .even: Image(systemName:"arrow.up.arrow.down")
                }
            }.symbolEffect(.pulse,options:.repeat(.continuous),isActive:tab.remoteActivity == .sync)
        }.accessibilityLabel("Sync").accessibilityValue(syncHint).help(syncHint+" ⇧⌘S")
    }

    private func counted(_ icon:String, _ count:Int) -> some View {
        HStack(spacing:2) {
            Image(systemName:icon)
            Text(SyncIndicator.count(count)).font(.callout.monospacedDigit().weight(.semibold))
        }.fixedSize()
    }
}
