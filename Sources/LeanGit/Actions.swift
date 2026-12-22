import AppKit
import SwiftUI
import GitCore

enum OperationSheet: Identifiable {
    case merge(MergePlan), checkout(SwitchPlan), recovery
    var id: String {
        switch self { case .merge: "merge"; case .checkout: "switch"; case .recovery: "recovery" }
    }
}

extension Session {
    func perform<T: Sendable>(_ title:String, _ task:@escaping @Sendable (Repository) throws -> T,
                              then:@escaping @MainActor (T) -> Void) {
        guard busy == nil else { return }
        busy = title
        error = nil
        notice = nil
        Task {
            defer { busy = nil; refresh() }
            do {
                let value = try await Task.detached(priority:.userInitiated) { [repo] in try task(repo) }.value
                then(value)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func write(_ label:String, _ body:@escaping @Sendable (Repository) throws -> String) {
        sheet = nil
        perform(label,body) { [self] message in
            notice = message
            source = ""
            afterWrite = true
        }
    }

    func mergePreview(_ from:Reference,_ to:Reference) {
        guard busy == nil, from.local, to.local, from.name != to.name else { return }
        if let comparison, comparison.source.name == from.name, comparison.target.name == to.name,
           (stale || comparison.source != from || comparison.target != to) {
            error = "Refresh this outdated comparison before merging."
            return
        }
        source = from.name
        destination = to.name
        perform("Checking the remote and merge result…",{ try $0.prepareMerge(from,into:to) }) { [self] in sheet = .merge($0) }
    }
    func dropBranch(_ token: String, on to:Reference) -> Bool {
        guard token.hasPrefix(id.uuidString+"|"),
              let from = branches.first(where: { id.uuidString+"|"+$0.name == token && $0.local }),
              to.local, from != to else { return false }
        mergePreview(from,to)
        return true
    }
    func requestSwitch(_ ref:Reference) {
        perform("Checking local work…",{ try $0.prepareSwitch(to:ref) }) { [self] in sheet = .checkout($0) }
    }
}

struct ActionSheet: View {
    @Bindable var tab:Session
    let purpose:OperationSheet
    @State private var carry = false
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                LeanMark(size:38)
                VStack(alignment:.leading) {
                    Text(tab.repo.name).font(.headline)
                    Text(tab.repo.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
            }
            Divider()
            switch purpose {
            case .merge(let plan): merge(plan)
            case .checkout(let plan): checkout(plan)
            case .recovery: recovery
            }
        }.padding(24).frame(width:530)
    }
    var cancel: some View {
        Button("Cancel") { tab.sheet = nil }.keyboardShortcut(.cancelAction)
    }
    func merge(_ plan:MergePlan) -> some View {
        Group {
            Text("Merge \(plan.source.short) into \(plan.target.short)").font(.title2.bold())
            Text("Create a merge commit and push it to **\(plan.publication)**. This may trigger automation.")
            Text(plan.updatesCurrent ? "Your current checkout will update." : "You stay on \(plan.checkout.short). Local edits are excluded.")
                .foregroundStyle(.secondary)
            Grid(alignment:.leading,horizontalSpacing:16) {
                ForEach([plan.source,plan.target]) { ref in
                    GridRow {
                        Text(ref.short).fontWeight(.medium)
                        Text(ref.oid).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    }
                }
            }
            Text("\(plan.incoming) incoming commits · \(plan.files.count) files in the merge result").font(.headline)
            if !plan.files.isEmpty {
                List(plan.files) { file in
                    HStack { Text(file.status).monospaced().foregroundStyle(.secondary); Text(file.path).lineLimit(1).truncationMode(.middle) }
                }.frame(height:145)
            }
            Text("Git will run configured hooks and use your existing credentials.").font(.caption).foregroundStyle(.secondary)
            HStack {
                cancel
                Button("Review files") { tab.sheet = nil; tab.compare() }
                Spacer()
                Button("Merge & Push") {
                    tab.write("Merging and verifying publication…") { try $0.integrate(plan) }
                }.buttonStyle(.borderedProminent)
            }
        }
    }
    func checkout(_ plan:SwitchPlan) -> some View {
        Group {
            Text("Switch to \(plan.to.short)?").font(.title2.bold())
            if plan.dirty {
                Text("Save staged, unstaged and non-ignored untracked files on **\(plan.from.short)**. Their contents remain local in Git, including a recovery copy. Lean Git restores them when you return.")
                if plan.restore == nil {
                    Toggle("Carry edits to \(plan.to.short) instead",isOn:$carry)
                }
            } else { Text("No local edits on \(plan.from.short).") }
            if let save = plan.restore {
                Label("Restore saved work at "+String(save.branch.oid.prefix(9)),systemImage:"tray.and.arrow.down")
            }
            Text("Pause editors and agents writing to this checkout before switching.").foregroundStyle(.secondary)
            HStack {
                cancel
                Spacer()
                Button(carry ? "Carry & Switch" : plan.dirty ? "Save & Switch" : "Switch Branch") {
                    let moving = carry
                    tab.write("Switching branches…") { try $0.switchBranch(plan,carry:moving) }
                }.buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder var recovery:some View {
        Text("Recovery").font(.title2.bold())
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                if let item = tab.integration {
                    Text("\(item.plan.source.short) → \(item.plan.publication) · \(item.phase)").font(.headline)
                    Text(item.worktree).textSelection(.enabled)
                    if let id = item.commit { Text(id).font(.caption.monospaced()).textSelection(.enabled) }
                    Text("Review the checkout and remote. Manual recovery leaves all commits and any unfinished work in place.")
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:item.worktree) }
                        if item.canRetry {
                            Button("Verify & Retry Push") { tab.write("Checking remote…") { try $0.retryPush() } }
                        }
                        Button("Handle Manually") {
                            tab.write("Keeping recovery files…") { try $0.leaveIntegrationForManualRecovery(); return "Left for manual recovery." }
                        }
                    }
                    Divider()
                }
                ForEach(tab.saves) { save in
                    Text("\(save.branch.short) · \(save.phase) · \(save.branch.oid.prefix(9))").font(.headline)
                    Text("Backup ref  "+save.backup).font(.caption.monospaced()).textSelection(.enabled)
                    if let oid = save.stash { Text("Stash  "+oid).font(.caption.monospaced()).textSelection(.enabled) }
                    HStack {
                        if save.branch.name == tab.snapshot?.current.branch && save.phase == "saved" {
                            Button("Restore Here") { tab.write("Restoring…") { try $0.restoreCurrentSave() } }
                        }
                        Button("Keep Copy · Stop Auto-Restore") {
                            tab.write("Preserving backup…") { try $0.keepForManualRecovery(save); return "Kept the recovery refs for manual restoration." }
                        }
                    }
                    Divider()
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.frame(height:290)
        Button("Done") { tab.sheet = nil }.keyboardShortcut(.cancelAction)
    }
}
