import SwiftUI
import GitCore

extension Session {
    func loadLedger() {
        guard ledger == nil else { return }
        if ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil,
           let data = UserDefaults.standard.data(forKey:"reviews."+repo.path),
           let saved = try? JSONDecoder().decode(ReviewLedger.self,from:data) {
            ledger = saved
        } else { ledger = ReviewLedger() }
    }

    func nextUnread(_ review:Comparison) -> Reference? {
        guard let ledger, let snapshot else { return nil }
        return reviewQueue?.next(after:review,marks:ledger,in:snapshot)
    }

    func setReviewed(_ review:Comparison, _ value:Bool, advance:Bool = false) {
        guard !stale, !reviewMismatch, !reading, review.count > 0,
              comparison?.source == review.source, comparison?.target == review.target else { return }
        perform("Checking reviewed tips…",{ repo in
            try repo.validate([review.source,review.target])
        }) { [self] _ in
            guard comparison?.source == review.source, comparison?.target == review.target,
                  !reviewMismatch, !stale else { return }
            loadLedger()
            ledger?.record(review,reviewed:value)
            if ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil,
               let ledger, let data = try? JSONEncoder().encode(ledger) {
                UserDefaults.standard.set(data,forKey:"reviews."+repo.path)
            }
            if advance, let next = nextUnread(review) {
                source = next.name
                compare(remember:false,queue:reviewQueue)
            }
        }
    }

    func openInbox() {
        guard snapshot != nil, busy == nil else { return }
        loadLedger()
        present(.inbox)
    }
}

struct ReviewInbox:View {
    @Bindable var tab:Session
    @State private var destination:String
    @State private var entries:[InboxBranch]?
    @State private var failure:String?
    @State private var reload = 0
    private struct Key:Equatable {
        let target:Reference?
        let generation:UUID?
        let reload:Int
    }

    init(tab:Session) {
        self.tab = tab
        let previous = tab.inboxDestination.flatMap { tab.snapshot?.branch(named:$0)?.name }
        _destination = State(initialValue:previous ?? tab.currentBranch?.name ?? tab.destination)
    }

    private var target:Reference? { tab.snapshot?.branch(named:destination) }
    private func open(_ item:InboxBranch, _ target:Reference, _ visible:[InboxBranch]) {
        guard tab.snapshot?.branch(named:item.source.name) == item.source, self.target == target else {
            failure = "Branches changed. Refresh the inbox to review the latest work."
            return
        }
        tab.sheet = nil
        tab.inboxDestination = target.name
        tab.source = item.source.name
        tab.destination = target.name
        tab.compare(remember:false,queue:ReviewQueue(target:target,sources:visible.map(\.source)))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Review inbox",systemImage:"tray.full").font(.title2.bold())
                Text(tab.repo.name).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Refresh",systemImage:"arrow.clockwise") { tab.refresh(); reload += 1 }
                    .labelStyle(.iconOnly).help("Refresh local branches")
                Button("Done") { tab.sheet = nil }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Text("Review into").foregroundStyle(.secondary)
                BranchPicker(tab:tab,ref:target,placeholder:"Destination",choice:$destination)
                Spacer()
                Picker("Scope",selection:$tab.inboxAll) {
                    Text("Agents").tag(false)
                    Text("All branches").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            HStack {
                TextField("Filter branches or commit titles",text:$tab.inboxQuery).textFieldStyle(.roundedBorder)
                Toggle("Include reviewed",isOn:$tab.includeReviewed)
            }
            Divider()
            if let target {
                if let failure {
                    ContentUnavailableView("Couldn’t load reviews",systemImage:"exclamationmark.triangle",description:Text(failure))
                } else if let entries {
                    results(entries,target)
                } else {
                    DelayedProgress(label:"Checking branches…").frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            } else {
                ContentUnavailableView("Choose a destination",systemImage:"arrow.triangle.branch")
            }
            Divider()
            Text(tab.inboxAll ? "Local and remote-tracking branches with unmerged commits. Fetch to update remote tips." :
                    "Includes agent/, agents/, co/, codex/, claude/ and other linked worktrees. Uses local Git data.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width:680,height:510)
        .task(id:Key(target:target,generation:tab.snapshot?.generation,reload:reload)) {
            entries = nil
            failure = nil
            guard let target, let snapshot = tab.snapshot else { return }
            let repo = tab.repo
            do {
                entries = try await read { try repo.inbox(into:target,trees:snapshot.trees) }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private func results(_ entries:[InboxBranch],_ target:Reference) -> some View {
        let query = tab.inboxQuery
        let ledger = tab.ledger ?? ReviewLedger()
        let visible = entries.filter {
            (tab.inboxAll || $0.agent) && (tab.includeReviewed || ledger.state($0.source,into:target) != .reviewed) &&
            (query.isEmpty || $0.source.matches(query) || $0.subject.localizedCaseInsensitiveContains(query))
        }
        if visible.isEmpty {
            ContentUnavailableView(query.isEmpty ? "Nothing waiting for review" : "No matches", systemImage:"tray",
                description:Text("Try another destination, scope or filter."))
        } else {
            List(visible) { item in
                let state = ledger.state(item.source,into:target)
                Button { open(item,target,visible) } label: {
                    HStack(spacing:10) {
                        Image(systemName:item.linked ? "folder" : item.source.remote ? "cloud" : "arrow.triangle.branch")
                            .foregroundStyle(.secondary).frame(width:20)
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.source.short).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Text(item.subject).lineLimit(1).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment:.trailing,spacing:4) {
                            Text(state.rawValue).fontWeight(.medium)
                                .foregroundStyle(state == .reviewed ? Color.secondary : LeanBrand.accent)
                            Text(item.date,format:.relative(presentation:.named)).font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName:"chevron.right").foregroundStyle(.tertiary)
                    }.padding(.vertical,5).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Review "+item.source.short+" against "+target.short)
            }.listStyle(.plain)
        }
    }
}
