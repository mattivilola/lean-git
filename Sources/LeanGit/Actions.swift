import AppKit
import SwiftUI
import GitCore

enum OperationSheet: Identifiable {
    case branchActions(Reference,Reference)
    case merge(MergePlan), checkout(SwitchPlan), recovery, create(Reference), sync(SyncPlan)
    case history(HistoryPlan), resolution, inbox, inspect(String,String)
    var id: String {
        switch self { case .branchActions: "branchActions"; case .merge: "merge"; case .checkout: "switch"; case .recovery: "recovery"; case .create: "create"; case .sync: "sync"; case .history: "history"; case .resolution: "resolution"; case .inbox: "inbox"; case .inspect: "inspect" }
    }
}

extension Session {
    func perform<T: Sendable>(_ title:String, progress:MergeProgress? = nil, _ task:@escaping @Sendable (Repository) throws -> T,
                              then:@escaping @MainActor (T) -> Void) {
        guard busy == nil else { return }
        busy = title
        mergeProgress = progress
        error = nil
        notice = nil
        Task {
            defer {
                progress?.finish()
                if notice == nil { mergeProgress = nil }
                remoteActivity = nil
                busy = nil
                refresh()
            }
            do {
                let value = try await Task.detached(priority:.userInitiated) { [repo] in try task(repo) }.value
                then(value)
            } catch {
                self.error = (progress.map { $0.failureContext+" · " } ?? "") + error.localizedDescription
            }
        }
    }

    func write(_ label:String, progress:MergeProgress? = nil, _ body:@escaping @Sendable (Repository) throws -> String) {
        guard busy == nil else { return }
        sheet = nil
        working.cancel()
        perform(label,progress:progress,body) { [self] message in
            if progress != nil { integration = nil }
            notice = message
            source = ""
            afterWrite = true
        }
    }

    func mergePreview(_ from:Reference,_ to:Reference) {
        guard busy == nil, from.local, to.local, from.name != to.name else { return }
        if let comparison, comparison.source.name != from.name || comparison.target.name != to.name {
            error = "Finish this review or compare the new branches before merging."
            return
        }
        if let comparison,
           (stale || comparison.source != from || comparison.target != to) {
            error = "Refresh this outdated comparison before merging."
            return
        }
        source = from.name
        destination = to.name
        let progress = MergeProgress(previewing:to.short)
        perform("Preparing merge preview…",progress:progress,{ try $0.prepareMerge(from,into:to,progress:progress) }) { [self] plan in
            rememberBranches(from,to)
            sheet = .merge(plan)
        }
    }
    var currentBranch: Reference? {
        guard let current = snapshot?.current else { return nil }
        guard let name = current.branch, let ref = snapshot?.branch(named:name), ref.oid == current.oid else { return nil }
        return ref
    }
    func fetchCurrent() {
        guard busy == nil, let branch = currentBranch else { return }
        remoteActivity = .fetch
        perform("Fetching…",{ try $0.fetch(branch) }) { [self] message in
            notice = message
            // A manual fetch checks the whole remote. A sync preview only checks one tip.
            recentFetchBranch = branch.name
            fetchExpiry?.cancel()
            fetchExpiry = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(900)) } catch { return }
                self?.recentFetchBranch = nil
            }
        }
    }
    func syncCurrent() {
        guard busy == nil, let branch = currentBranch else { return }
        remoteActivity = .sync
        working.cancel()
        perform("Checking upstream…",{ try $0.syncCurrent(branch) }) { [self] result in
            switch result {
            case .fastForwarded(let message):
                notice = message
                source = ""
                afterWrite = true
            case .review(let plan): sheet = .sync(plan)
            }
        }
    }
    func reviewSync() {
        guard busy == nil, let branch = currentBranch else { return }
        remoteActivity = .sync
        perform("Checking upstream…",{ try $0.prepareSync(branch) }) { self.sheet = .sync($0) }
    }
    func requestSwitch(_ ref:Reference) {
        perform("Checking local work…",{ try $0.prepareSwitch(to:ref) }) { [self] in sheet = .checkout($0) }
    }
}

struct ActionSheet: View {
    @Bindable var tab:Session
    let purpose:OperationSheet
    @State private var carry = false
    @State private var branchName = ""
    var body: some View {
        if case .history(let plan) = purpose { HistoryPanel(tab:tab,plan:plan) }
        else if case .inbox = purpose { ReviewInbox(tab:tab) }
        else if case .resolution = purpose { ResolutionPanel(tab:tab) }
        else if case .inspect(let path,let oid) = purpose { InspectPanel(tab:tab,path:path,oid:oid) }
        else { standard }
    }
    var standard:some View {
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
            case let .branchActions(from,to):
                Text(from.short+" → "+to.short).font(.title2.bold()).lineLimit(2)
                let valid = tab.snapshot?.branch(named:from.name) == from && tab.snapshot?.branch(named:to.name) == to
                if !valid { Text("A branch moved. Close this sheet and drag again.").foregroundStyle(.orange) }
                VStack(alignment:.leading,spacing:10) {
                    Button("Compare changes") {
                        tab.sheet = nil
                        tab.source = from.name
                        tab.destination = to.name
                        tab.compare()
                    }
                    Button("Merge & Push "+from.short+" into "+to.short+"…") {
                        tab.sheet = nil
                        tab.mergePreview(from,to)
                    }
                    if tab.currentBranch == to {
                        Button("Merge "+from.short+" into "+to.short+" locally…") {
                            tab.sheet = nil
                            tab.previewHistory(.merge,target:from)
                        }
                    }
                    Button("Rebase "+from.short+" onto "+to.short+"…") {
                        tab.sheet = nil
                        tab.previewHistory(.rebase,target:to)
                    }.disabled(tab.currentBranch != from)
                    if tab.currentBranch != from {
                        Text("Check out "+from.short+" first to rebase it.").foregroundStyle(.secondary)
                    }
                }.disabled(!valid)
                Divider()
                HStack { cancel; Spacer(); Text("Review the preview before confirming.").foregroundStyle(.secondary) }
            case .merge(let plan): merge(plan)
            case .checkout(let plan): checkout(plan)
            case .recovery: recovery
            case .history, .resolution, .inbox, .inspect: EmptyView()
            case .create(let branch):
                Text("Create a branch from "+branch.short).font(.title2.bold())
                TextField("feature/branch-name",text:$branchName).textFieldStyle(.roundedBorder)
                Text("The new branch starts at "+String(branch.oid.prefix(9))+". Use the switch arrow to move to it. Your edits stay here.")
                HStack {
                    cancel
                    Spacer()
                    Button("Create Branch") {
                        let name = branchName
                        tab.sheet = nil
                        tab.perform("Creating branch…",{ try $0.createBranch(name,from:branch) }) { ref in
                            tab.revealCurrentFolder(ref.name)
                            tab.filter = ""
                            tab.notice = "Created "+ref.short
                        }
                    }.buttonStyle(.borderedProminent).disabled(branchName.isEmpty)
                }
            case .sync(let plan): synchronize(plan)
            }
        }.padding(24).frame(width:530)
    }
    @ViewBuilder func synchronize(_ plan:SyncPlan) -> some View {
        let diverged = plan.incoming > 0 && plan.outgoing > 0
        let publish = plan.remoteOID == nil || plan.outgoing > 0
        let ready = publish || plan.incoming > 0 || plan.firstPush
        Text(plan.branch.short+"  ↔  "+plan.destination).font(.title2.bold())
        Text("Local "+String(plan.branch.oid.prefix(12))+"   Remote "+(plan.remoteOID.map { String($0.prefix(12)) } ?? "New branch"))
            .font(.body.monospaced())
        Text("\(plan.incoming) incoming · \(plan.outgoing) outgoing").font(.headline)
        if diverged {
            Text("Branches diverged. Compare them and reconcile the histories before syncing.").foregroundStyle(.orange)
        } else if plan.pullBlockedByEdits {
            Label("Review your local changes before pulling. You can stash, commit or discard them.",
                  systemImage:"square.and.pencil")
        } else if plan.remoteOID == nil {
            Text("Publish a new branch and set its upstream. Outgoing commits exclude locally known history on this remote.")
        } else if plan.incoming > 0 {
            Text("Fast-forward only. Your working tree must be clean.")
        } else if !ready { Text("Up to date") }
        else if plan.firstPush { Text("Set this branch as your upstream.") }
        if !plan.subjects.isEmpty {
            Text(plan.incoming > 0 ? "Incoming commits · up to 50" : "Outgoing commits · up to 50").foregroundStyle(.secondary)
            List(Array(plan.subjects.enumerated()),id:\.offset) { _, subject in
                Text(subject).lineLimit(2).textSelection(.enabled)
            }.frame(height:150)
        }
        HStack {
            cancel
            Spacer()
            if diverged {
                Button("Compare") {
                    tab.sheet = nil
                    tab.source = plan.branch.name
                    tab.destination = "refs/remotes/"+plan.destination
                    tab.compare()
                }.keyboardShortcut(.defaultAction)
            } else if plan.pullBlockedByEdits {
                Button("View Changes") { tab.openChanges() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else if ready {
                Button(publish ? "Push" : plan.incoming > 0 ? "Pull Fast-Forward" : "Set Upstream") {
                    tab.write("Synchronizing…") { try $0.sync(plan) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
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
                    let progress = MergeProgress(plan)
                    tab.write("Merge & Push…",progress:progress) { try $0.integrate(plan,progress:progress) }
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
                    if item.sparse == true {
                        Text("This temporary folder can look empty. Git kept the files in its index. Check the commit and remote before retrying.")
                    } else {
                        Text("Review the checkout and remote. Manual recovery leaves all commits and any unfinished work in place.")
                    }
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:item.worktree) }
                        if item.canRetry {
                            Button("Verify & Retry Push") {
                                let progress = MergeProgress(item.plan,retry:true)
                                tab.write("Checking remote…",progress:progress) { try $0.retryPush(progress:progress) }
                            }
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
