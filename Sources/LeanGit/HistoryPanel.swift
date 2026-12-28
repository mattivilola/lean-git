import SwiftUI
import GitCore

extension Session {
    func previewHistory(_ kind:LocalAction, target:Reference? = nil, commit:String? = nil) {
        guard let owner = currentBranch else { return }
        let id = commit ?? selection?.id
        perform("Preparing "+kind.rawValue.lowercased()+"…",{
            try $0.historyPlan(kind,owner:owner,target:target,commit:id)
        }) { self.sheet = .history($0) }
    }
    func inspect(_ file:Change) {
        guard !reading, let oid = file.status == "D" ? before : after else { return }
        present(.inspect(file.path,oid))
    }
}

struct HistoryPanel: View {
    let tab:Session
    let plan:HistoryPlan
    @State private var steps:[ReplayStep] = []
    private var rebase:Bool { plan.action == .rebase }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                LeanMark(size:34)
                Text(title).font(.title2.bold()).lineLimit(2)
                Spacer()
            }
            Text("Current  "+plan.owner.oid+"\nTarget   "+plan.tip)
                .font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
            Divider()
            if rebase {
                Text("Replay oldest first. Move commits with the arrows or fold a change into the previous commit with Fixup. Fixup keeps the earlier message.")
                if steps.isEmpty { Text("No local commits to replay. This will fast-forward your branch.") }
            } else {
                Text(plan.action == .merge ? "Create a local merge commit. Nothing will be pushed." :
                        plan.action == .pick ? "Apply the selected changes as a new local commit." : "Create a new commit reversing this change.")
            }
            if !steps.isEmpty {
                List {
                    ForEach(Array(steps.enumerated()),id:\.element.id) { index,step in
                        HStack(spacing:8) {
                            if rebase {
                                Button("Up",systemImage:"arrow.up") { move(index,-1) }.disabled(index == 0)
                                Button("Down",systemImage:"arrow.down") { move(index,1) }.disabled(index+1 == steps.count)
                                Toggle("Fixup",isOn:Binding(get:{ step.fixup },set:{ steps[index].fixup = $0 }))
                                    .disabled(index == 0)
                            }
                            Text(step.id.prefix(9)).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(step.commit.subject).lineLimit(2).help(step.commit.subject)
                        }.buttonStyle(.borderless)
                    }
                }.frame(height:min(255,CGFloat(steps.count)*50+30))
            }
            if rebase {
                Label("Rebase rewrites commit IDs. Avoid shared branches. Lean Git does not force-push.",systemImage:"exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("Pause other writers. Lean Git saves the original tip under refs/lean-git/history/. If Git pauses, choose Resolve & Continue.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { tab.sheet = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(plan.action.rawValue+" Locally") {
                    let replay = steps
                    tab.write("Applying local changes…") { [plan] in try $0.beginHistory(plan,replay:replay) }
                }.buttonStyle(.borderedProminent).disabled(steps.count != plan.steps.count)
            }
        }.padding(22).frame(width:610).onAppear { steps = plan.steps }
    }
    var title:String {
        if let target = plan.target {
            return rebase ? "Rebase "+plan.owner.short+" onto "+target.short : "Merge "+target.short+" into "+plan.owner.short
        }
        return plan.action.rawValue+" on "+plan.owner.short
    }
    func move(_ from:Int,_ offset:Int) {
        steps.swapAt(from,from+offset)
        steps[0].fixup = false
    }
}

struct InspectPanel: View {
    let tab: Session
    let path, oid: String
    @State private var lines:[Attribution] = []
    @State private var history:[Commit] = []
    @State private var mode = 0
    @State private var query = ""
    @State private var failure:String?
    @State private var loading = true

    var body:some View {
        VStack(spacing:12) {
            HStack {
                Image(systemName:"doc.text")
                Text(path).font(.headline).lineLimit(1).truncationMode(.middle).help(path)
                Text(oid.prefix(9)).monospaced().foregroundStyle(.secondary)
                Spacer()
                Button("Done") { tab.sheet = nil }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("View",selection:$mode) {
                    Text("Blame").tag(0)
                    Text("File history").tag(1)
                }.labelsHidden().pickerStyle(.segmented).frame(width:220)
                Spacer()
                TextField("Filter lines, author or commit",text:$query).textFieldStyle(.roundedBorder).frame(width:255)
            }
            if loading { Spacer(); ProgressView(); Spacer() }
            else if let failure { Spacer(); Text(failure); Spacer() }
            else if mode == 0 {
                List(lines.filter { match([$0.content,$0.author,$0.commit,$0.subject]) }) { line in
                    HStack(spacing:9) {
                        Button(String(line.commit.prefix(9))) { open(line.commit) }.buttonStyle(.link)
                        Text(line.author).lineLimit(1).frame(width:110,alignment:.leading)
                        Text(line.date,format:.dateTime.year().month().day()).foregroundStyle(.secondary).frame(width:110)
                        Text("\(line.id)").foregroundStyle(.tertiary).frame(width:42,alignment:.trailing)
                        Text(verbatim:line.content).textSelection(.enabled).lineLimit(1).help(line.content)
                    }.font(.system(size:12,design:.monospaced)).help(line.subject)
                }.listStyle(.bordered)
            } else {
                List(history.filter { match([$0.author,$0.subject,$0.id]) }) { item in
                    Button { open(item.id) } label: {
                        HStack {
                            Text(item.id.prefix(9)).font(.body.monospaced()).foregroundStyle(LeanBrand.accent)
                            Text(item.subject).lineLimit(1)
                            Spacer()
                            Text(item.author).foregroundStyle(.secondary)
                            Text(item.date,style:.date)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.listStyle(.bordered)
            }
            Text(mode == 0 ? "Choose a commit ID to inspect the change that last touched a line." :
                     "Up to 300 commits, following renames. Choose a commit to inspect its files.")
                .foregroundStyle(.secondary).font(.callout)
        }.padding(18).frame(width:910,height:555)
            .task(id:mode) {
                failure = nil
                loading = true
                let blame = mode == 0
                let task = Task.detached(priority:.userInitiated) { [repo=tab.repo,oid,path] in
                    if blame { return (try repo.attribution(path,at:oid),[Commit]()) }
                    return ([Attribution](),try repo.fileHistory(path,at:oid))
                }
                do {
                    let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                    try Task.checkCancellation()
                    lines = value.0
                    history = value.1
                } catch {
                    if Task.isCancelled { return }
                    failure = error.localizedDescription
                }
                loading = false
            }
    }
    func match(_ fields:[String]) -> Bool { query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) } }
    func open(_ id:String) {
        tab.sheet = nil
        tab.perform("Loading commit…",{ try $0.lookupCommit(id) }) {
            tab.changesOpen = false
            tab.select($0)
        }
    }
}

struct LocalMenu: View {
    let tab:Session
    var includeCommitActions = true
    var body:some View {
        if let owner = tab.currentBranch {
            if let other = tab.selectedRef?.name == owner.name ? tab.targetRef : tab.selectedRef, other.name != owner.name {
                Button("Rebase "+owner.short+" onto "+other.short+"…") { tab.previewHistory(.rebase,target:other) }
                Button("Merge "+other.short+" into "+owner.short+" locally…") { tab.previewHistory(.merge,target:other) }
            }
            if includeCommitActions, let selection = tab.selection, selection.parents.count <= 1, tab.comparison == nil {
                Button("Cherry-pick "+String(selection.id.prefix(9))+"…") { tab.previewHistory(.pick) }
                Button("Revert "+String(selection.id.prefix(9))+"…") { tab.previewHistory(.revert) }
            }
        }
        if let file = tab.file { Button("Blame & History…") { tab.inspect(file) } }
    }
}
