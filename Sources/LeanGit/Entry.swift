import SwiftUI
import AppKit
import GitCore

@main struct LeanGit: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var updates = Updates()
    @AppStorage("showStatusBar") private var showStatusBar = true
    @State private var work = Workspace()
    var body: some Scene {
        Window("Lean Git", id: "workspace") {
            WorkspaceView(work: work)
                .frame(minWidth: 980, minHeight: 610)
                .preferredColorScheme(work.captureScheme)
                .tint(LeanBrand.accent)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    if !NSApp.isHidden && work.active?.snapshot != nil && work.active?.loading == false { work.active?.refresh() }
                    work.active?.working.resume()
                    work.refreshBadges()
                }
                .onReceive(NotificationCenter.default.publisher(for:NSWindow.didChangeOcclusionStateNotification)) { _ in
                    work.active?.working.resume()
                }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)) { _ in
                    work.active?.deactivate()
                    work.cancelBadges()
                }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.didUnhideNotification)) { _ in
                    work.active?.activate()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    work.active?.refresh()
                }
                .task {
                    delegate.workspace = work
                    if ProcessInfo.processInfo.environment["LEANGIT_PROFILE"] != nil { await profileCheckout(work) }
                    else {
                        await captureIfRequested(work)
                        // Let the first repository draw before configuring the network updater.
                        try? await Task.sleep(for:.milliseconds(800))
                        if !Task.isCancelled { updates.start() }
                    }
                }
        }
        .defaultSize(width: 1380,height: 840)
        .commands {
            CommandGroup(after:.appInfo) {
                Button("Check for Updates…") { updates.check() }.disabled(!updates.available)
                Toggle("Automatically Check for Updates",isOn:Binding(get:{updates.checks},set:updates.enableChecks))
                    .disabled(!updates.available)
                Toggle("Download Updates Automatically",isOn:Binding(get:{updates.install},set:updates.enableDownloads))
                    .disabled(!updates.available || !updates.checks)
                if let failure = updates.failure { Text(failure) }
            }
            CommandGroup(replacing:.newItem) {
                Button("Open Repository…") { work.choose() }.keyboardShortcut("o")
                Button("Switch Repository…") { work.picker = true }.keyboardShortcut("p")
                Button("Close Repository") { if let tab = work.active { work.close(tab) } }
                    .keyboardShortcut("w",modifiers:[.command,.shift])
            }
            CommandMenu("Repository") {
                Button("Resolve & Continue…") { work.active?.present(.resolution) }
                    .keyboardShortcut("r",modifiers:[.command,.shift])
                    .disabled(work.active == nil || work.active?.slow == true)
                if let tab = work.active { LocalMenu(tab:tab) }
                Divider()
                Button("Changes and Commit…") { work.active?.openChanges() }
                    .keyboardShortcut("g",modifiers:[.command,.shift])
                    .disabled(work.active?.currentBranch == nil || work.active?.slow == true)
                Button("New Branch…") { if let b = work.active?.currentBranch { work.active?.present(.create(b)) } }
                    .keyboardShortcut("b",modifiers:[.command,.shift])
                    .disabled(work.active?.currentBranch == nil || work.active?.slow == true)
                Divider()
                Button("Fetch") { work.active?.fetchCurrent() }
                    .keyboardShortcut("f",modifiers:[.command,.shift])
                    .disabled(work.active?.currentBranch == nil || work.active?.slow == true)
                Button("Pull or Push…") { work.active?.reviewSync() }
                    .keyboardShortcut("s",modifiers:[.command,.shift])
                    .disabled(work.active?.currentBranch == nil || work.active?.slow == true)
            }
            CommandMenu("Review") {
                Toggle("Show Status Bar", isOn:$showStatusBar)
                Divider()
                Button("Refresh") { work.active?.refresh(force:true) }.keyboardShortcut("r")
                Button("Review Inbox…") { work.active?.openInbox() }
                    .keyboardShortcut("i",modifiers:[.command,.shift])
                    .disabled(work.active?.snapshot == nil || work.active?.sheet != nil)
                Button("Compare Branches") { work.active?.compare() }.keyboardShortcut("k").disabled(work.active?.canCompare != true)
                Button("Preview Merge & Push…") {
                    if let tab = work.active, let from = tab.selectedRef, let to = tab.targetRef { tab.mergePreview(from,to) }
                }.keyboardShortcut("m",modifiers:[.command,.shift])
                Button("Find Commit…") { work.active?.findCommit() }.keyboardShortcut("f")
                    .disabled(work.active?.snapshot == nil || work.active?.sheet != nil || work.picker)
                Button("Back to History") { work.active?.back() }.keyboardShortcut(.escape,modifiers:[])
                Divider()
                ForEach(Array(work.tabs.prefix(9).enumerated()),id:\.element.id) { index,tab in
                    Button(tab.repo.name) { work.focus(tab) }.keyboardShortcut(KeyEquivalent(Character(String(index+1))))
                }
            }
        }
    }
}

struct WorkspaceView: View {
    @Bindable var work: Workspace
    @AppStorage("showStatusBar") private var showStatusBar = true
    @State private var sidebar = true
    @State private var inspector = true
    // Held here so that it survives a visit to Changes.
    @State private var split = false
    @State private var find = ""
    @FocusState private var finding: Bool
    private var found: [Session] { work.tabs.filter { find.isEmpty || $0.repo.path.localizedCaseInsensitiveContains(find) } }
    var body: some View {
        VStack(spacing:0) {
            if let tab = work.active {
                tabs
                Divider()
                if tab.snapshot == nil && tab.error == nil {
                    DelayedProgress(label:"Opening "+tab.repo.name).frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    HSplitView {
                        if sidebar { Sidebar(tab:tab,work:work).frame(minWidth:172,idealWidth:212,maxWidth:238) }
                        if tab.changesOpen {
                            ChangesPanel(tab:tab).id(tab.id).frame(minWidth:651,maxWidth:.infinity)
                        } else {
                            History(split:$split,tab:tab).frame(minWidth:445,maxWidth:.infinity)
                            if inspector { Details(tab:tab).frame(minWidth:260,idealWidth:308,maxWidth:328) }
                        }
                    }.sheet(item:Bindable(tab).sheet) { purpose in ActionSheet(tab:tab,purpose:purpose) }
                    if showStatusBar {
                        Divider()
                        StatusBar(tab:tab)
                    }
                }
            } else {
                ContentUnavailableView {
                    VStack(spacing: 12) {
                        LeanMark(size: 112)
                        Text("Lean Git").font(.system(size: 30, weight: .bold))
                    }
                } description: {
                    Text("Review branches and committed changes without switching checkouts.")
                } actions: {
                    Button("Open Repository…") { work.choose() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .background(Color(nsColor:.windowBackgroundColor))
        .onChange(of:work.active?.snapshot != nil || work.active?.error != nil,initial:true) { _,ready in
            if ready { work.firstDrawn() }
        }
        .toolbar {
            ToolbarItem(placement:.navigation) {
                Button("Toggle sidebar",systemImage:"sidebar.left") { sidebar.toggle() }
            }
            ToolbarItem(placement:.principal) {
                if let tab = work.active {
                    HStack(spacing:12) {
                        HStack(spacing:6) { LeanMark(size: 22); Text(tab.repo.name).fontWeight(.semibold) }
                        if let current = tab.snapshot?.current {
                            Divider().frame(height:15)
                            HStack(spacing:6) { Image(systemName:"arrow.triangle.branch"); Text(current.label) }.foregroundStyle(.secondary)
                        }
                    }.fixedSize()
                }
            }
            ToolbarItemGroup {
                if let tab = work.active, let branch = tab.currentBranch {
                    Group {
                        Button("Changes",systemImage:"square.and.pencil") { tab.openChanges() }.help("Changes and commit ⇧⌘G")
                        Button("Branch",systemImage:"arrow.triangle.branch") { tab.present(.create(branch)) }.help("New branch ⇧⌘B")
                        Button("Fetch",systemImage:"arrow.down.circle") { tab.fetchCurrent() }.help("Fetch ⇧⌘F")
                        Button("Sync",systemImage:"arrow.up.arrow.down") { tab.reviewSync() }.help("Review pull or push ⇧⌘S")
                    }.disabled(tab.slow)
                }
                Button { work.active?.refresh(force:true) } label: {
                    Label { Text("Refresh") } icon: { RefreshIcon(loading:work.active?.loading == true) }
                }.accessibilityLabel("Refresh").help("Refresh ⌘R")
                Button("Switch repository",systemImage:"magnifyingglass") { work.picker = true }
                Button("Toggle inspector",systemImage:"sidebar.right") { inspector.toggle() }
                    .disabled(work.active?.changesOpen == true)
            }
        }
        .sheet(isPresented:$work.picker) {
            VStack {
                TextField("Find repository or worktree",text:$find).textFieldStyle(.roundedBorder).focused($finding)
                    .onSubmit {
                        guard !find.isEmpty, let first = found.first else { return }
                        work.focus(first); work.picker = false
                    }
                let matches = found
                List(matches) { tab in
                    Button { work.focus(tab); work.picker = false } label: {
                        VStack(alignment:.leading) { Text(tab.repo.name).bold(); Text(tab.repo.path).foregroundStyle(.secondary) }
                            .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .listRowBackground(!find.isEmpty && tab === matches.first ? LeanBrand.accent.opacity(0.13) : Color.clear)
                }
                HStack { Button("Open Repository…") { work.picker = false; work.choose() }; Spacer()
                    Button("Done") { work.picker = false }.keyboardShortcut(.cancelAction) }
            }.padding().frame(width:510,height:360)
                .onAppear { find = ""; finding = true }
        }
        .alert("Unable to open repository",isPresented: Binding(get:{work.openError != nil},set:{_ in work.openError = nil})) {
            Button("OK") { work.openError = nil }
        } message: { Text(work.openError ?? "") }
    }
    private var tabs: some View { RepositoryTabs(work:work) }
}

struct Sidebar: View {
    @Bindable var tab: Session
    let work: Workspace
    @State private var showRemote = false
    @State private var showTags = false
    @State private var showLocal = true
    @State private var showTrees = true
    var body: some View {
        VStack(spacing:0) {
            Button { tab.openInbox() } label: {
                HStack {
                    Label("Review inbox",systemImage:"tray.full")
                    Spacer()
                    Text("⇧⌘I").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal,13).padding(.top,12)
                .disabled(tab.snapshot == nil || tab.slow)
            TextField("Filter branches and tags",text:$tab.filter).textFieldStyle(.roundedBorder).padding(10)
            if let snapshot = tab.snapshot {
                List {
                    outline("Local",snapshot.locals,tab.branchMatches?.locals,snapshot.localCount,$showLocal)
                    DisclosureGroup(isExpanded:$showTrees) {
                        ForEach(snapshot.trees) { tree in
                            Button { work.open(tree.path) } label: {
                                Label(tree.label,systemImage:tree == snapshot.current ? "folder.fill" : "folder")
                                    .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(tree.path)
                        }
                    } label: { title("Worktrees",snapshot.trees.count) }
                    outline("Remotes",snapshot.remotes,tab.branchMatches?.remotes,snapshot.branches.count-snapshot.localCount,$showRemote)
                    tags(snapshot.tags)
                }.listStyle(.sidebar)
            } else { Spacer() }
            Divider()
            if tab.paused {
                Button("Resolve & Continue…") { tab.present(.resolution) }
                    .buttonStyle(.borderedProminent).padding(10).disabled(tab.slow)
            } else {
            Button { tab.openChanges() } label: {
                HStack {
                    Label("Changes & Commit",systemImage:"square.and.pencil")
                    Spacer()
                    WorkBadge(badge:tab.working.badge,tracking:false)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(12).disabled(tab.slow || tab.currentBranch == nil)
            }
        }.background(.background.secondary)
    }
    func title(_ name:String,_ count:Int) -> some View {
        HStack { Text(name).fontWeight(.semibold); Spacer(); Text("\(count)").monospacedDigit().foregroundStyle(.secondary) }
    }
    func outline(_ name:String,_ folders:BranchFolders,_ matches:[BranchFolders.Row]?,_ total:Int,_ expanded:Binding<Bool>) -> some View {
        let filtering = tab.branchMatches != nil
        let rows = matches ?? (expanded.wrappedValue ? folders.rows(expanded:tab.expanded,query:"") : [])
        return DisclosureGroup(isExpanded:filtering ? .constant(true) : expanded) {
            ForEach(rows) { row in
                Group {
                    if let ref = row.ref {
                        branch(ref,row.title)
                    } else {
                        let open = filtering || tab.expanded.contains(row.id)
                        Button { tab.toggleFolder(row.id) } label: {
                            HStack(spacing:6) {
                                Image(systemName:open ? "chevron.down" : "chevron.right").font(.caption2).frame(width:9)
                                Image(systemName:open ? "folder.fill" : "folder")
                                Text(row.title).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("\(row.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }.padding(.vertical,3).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(filtering).accessibilityValue(open ? "Expanded" : "Collapsed")
                    }
                }.padding(.leading,CGFloat(min(5,row.depth)*12))
            }
        } label: { title(name,filtering ? rows.filter { $0.ref != nil }.count : total) }
    }
    func tags(_ refs:[Reference]) -> some View {
        let filtering = tab.branchMatches != nil
        let matches = tab.branchMatches?.tags ?? refs
        return DisclosureGroup(isExpanded:filtering ? .constant(true) : $showTags) {
            if showTags || filtering {
                ForEach(matches) { ref in branch(ref,ref.short) }
            }
        } label: { title("Tags",matches.count) }
    }
    func branch(_ ref:Reference,_ label:String) -> some View {
        let current = tab.snapshot?.current.branch == ref.name
        return HStack {
                    Button { tab.reveal(ref) } label: {
                        HStack {
                        Image(systemName:current ? "checkmark.circle.fill" : ref.tag ? "tag" : "arrow.triangle.branch")
                            .foregroundStyle(current ? LeanBrand.accent : .secondary)
                        Text(label).lineLimit(1).truncationMode(.middle).fontWeight(current ? .semibold : .regular)
                        Spacer()
                        if current { WorkBadge(badge:tab.working.badge,files:false) }
                        if tab.saves.contains(where: { $0.branch.name == ref.name }) {
                            Image(systemName:"tray.full").help("Saved work")
                        }
                        }.padding(.vertical,3).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if !current, let target = tab.reviewTarget(ref) {
                        let label = "Review "+ref.short+" against "+target.short
                        Button(label,systemImage:"eye") { tab.review(ref) }
                            .buttonStyle(.borderless).labelStyle(.iconOnly).help(label)
                    }
                    if ref.local && !current {
                            Button("Switch",systemImage:"arrow.right.circle") {
                                if let tree = tab.snapshot?.trees.first(where: { $0.branch == ref.name }) {
                                    work.open(tree.path)
                                } else { tab.requestSwitch(ref) }
                            }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Switch to "+ref.short)
                        }
                }.help(ref.name)
                    .contextMenu {
                        if !current, let target = tab.reviewTarget(ref) {
                            Button("Review against "+target.short) { tab.review(ref) }
                        }
                        if ref.local && !current {
                            Button("Switch to "+ref.short+"…") { tab.requestSwitch(ref) }
                        }
                        if !current, !ref.tag, let owner = tab.currentBranch {
                            Button("Rebase "+owner.short+" onto "+ref.short+"…") { tab.previewHistory(.rebase,target:ref) }
                            Button("Merge "+ref.short+" into "+owner.short+" locally…") { tab.previewHistory(.merge,target:ref) }
                        }
                        if ref.local, let to = tab.targetRef, to.local, to != ref {
                            Button("Merge & Push into "+to.short+"…") { tab.mergePreview(ref,to) }
                        }
                    }
                    .draggable(tab.id.uuidString+"|"+ref.name)
                    .dropDestination(for:String.self) { items,_ in
                        guard let item = items.first else { return false }
                        return tab.dropBranch(item,on:ref)
                    }
    }

}

/// Operation state, errors and recovery, shared by History and Changes.
struct Banners: View {
    let tab:Session
    // Changes shows progress in its header, where it does not move the layout on every stage.
    var showsBusy = true
    var body: some View {
        let busy = showsBusy ? tab.busy : nil
        if busy != nil || tab.integration != nil || !tab.saves.isEmpty || tab.notice != nil {
            HStack {
                if let busy { ProgressView().controlSize(.small); Text(busy) }
                else if tab.integration != nil { Label("Check unfinished integration",systemImage:"exclamationmark.triangle") }
                else if let notice = tab.notice { Text(notice); Button("Dismiss",systemImage:"xmark"){tab.notice=nil}.labelStyle(.iconOnly) }
                Spacer()
                if tab.integration != nil || !tab.saves.isEmpty {
                    Button("Recovery (\(tab.saves.count + (tab.integration == nil ? 0 : 1)))") { tab.present(.recovery) }.disabled(tab.slow)
                }
            }.padding(10).background(LeanBrand.accent.opacity(0.08))
        }
        if let error = tab.error {
            HStack { Text(error); Spacer(); Button("Dismiss") { tab.error = nil } }.padding(9).background(.orange.opacity(0.14))
        }
        if tab.stale {
            HStack { Label("Branches changed since this review",systemImage:"exclamationmark.triangle")
                Spacer(); Button("Refresh review") { tab.compare(remember:false) }.disabled(!tab.canCompare) }.padding(9).background(.orange.opacity(0.15))
        }
    }
}

struct History: View {
    @Binding var split:Bool
    @FocusState private var searching: Bool
    @Bindable var tab: Session
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                branchMenu(tab.selectedRef,placeholder:"Source",choice:$tab.source)
                Image(systemName:"arrow.right").foregroundStyle(.secondary)
                branchMenu(tab.targetRef,placeholder:"Destination",choice:$tab.destination)
                Spacer(minLength:0)
                Menu {
                    LocalMenu(tab:tab)
                    Divider()
                    Button("Resolve & Continue…") { tab.present(.resolution) }
                } label: { Image(systemName:"ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().help("Local history actions").disabled(tab.slow)
                Button("Compare") { tab.compare() }.disabled(!tab.canCompare)
                Button("Merge & Push…") {
                    if let from = tab.selectedRef, let to = tab.targetRef { tab.mergePreview(from,to) }
                }.disabled(!tab.canCompare || tab.selectedRef?.local != true || tab.targetRef?.local != true || tab.slow || tab.stale || tab.reading || tab.reviewMismatch || tab.comparison?.count == 0)
                    .buttonStyle(.borderedProminent)
            }.padding(.horizontal,12).frame(height:47)
            Divider()
            Banners(tab:tab)
            if let snapshot = tab.snapshot {
                HStack {
                    if let file = tab.file {
                        Button(tab.comparison == nil ? "History" : "Review",systemImage:"chevron.left") { tab.closePatch() }.buttonStyle(.plain)
                        Divider().frame(height:15)
                        Text(file.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer()
                        Button("Blame & History…") { tab.inspect(file) }.disabled(tab.slow)
                    } else if let review = tab.comparison {
                        Text("Incoming").fontWeight(.semibold)
                        Text(review.count > review.incoming.count ? "First \(review.incoming.count) of \(review.count)" : "\(review.count) commits")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("All files (\(review.files.count))") { tab.allChanges() }.disabled(tab.selection == nil)
                        Button("Done") { tab.endComparison() }
                    } else {
                        Text("History").fontWeight(.semibold)
                        Text("\(snapshot.commits.count) loaded").foregroundStyle(.secondary)
                        Spacer()
                        TextField("Search loaded commits",text:$tab.search).textFieldStyle(.roundedBorder).frame(maxWidth:210)
                            .focused($searching).help("Find commits ⌘F")
                    }
                }.padding(.horizontal,13).frame(height:39)
                Divider()
                if let review = tab.comparison, tab.file == nil {
                    IncomingList(tab:tab,review:review)
                } else if snapshot.commits.isEmpty {
                    ContentUnavailableView("No commits yet",systemImage:"clock")
                } else if split, let file = tab.file {
                    SplitPatch(tab:tab).id(file.id)
                } else {
                    Rows(tab:tab,snapshot:tab.historyFilter?.snapshot ?? snapshot,query:tab.historyFilter?.query ?? "",
                         matches:tab.historyFilter?.indexes,selected:tab.selection?.id,file:tab.file,lines:tab.patch)
                        .overlay { if tab.file != nil && tab.patch.isEmpty { DelayedProgress() } }
                }
                Divider()
                HStack {
                    if let review = tab.comparison, tab.file == nil {
                        Text(review.source.short+" → "+review.target.short).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if tab.reviewMismatch {
                            Text("Selection changed · Compare again").foregroundStyle(.secondary)
                        } else if review.count > 0 {
                            let reviewed = tab.ledger?.state(review.source,into:review.target) == .reviewed
                            Button(reviewed ? "Mark unread" : "Mark reviewed",systemImage:reviewed ? "arrow.uturn.backward" : "checkmark.circle") {
                                tab.setReviewed(review,!reviewed)
                            }.disabled(tab.stale || tab.reading || tab.busy != nil)
                        }
                        Button("Inbox",systemImage:"tray") { tab.openInbox() }
                    } else if tab.file == nil {
                        Button("Jump to HEAD") { if let c = snapshot.commits.first(where: { $0.id == snapshot.current.oid }) { tab.search = ""; tab.select(c) } }
                        Spacer()
                        if snapshot.commits.count == tab.limit && tab.limit < 10000 {
                            Button("Load older commits") { tab.limit = min(tab.limit * 3,10000); tab.refresh() }
                        }
                    } else {
                        Picker("Layout",selection:$split) {
                            Text("Unified").tag(false)
                            Text("Side by side").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        Spacer()
                        Text("Committed changes only").foregroundStyle(.secondary)
                    }
                }.padding(.horizontal,12).frame(height:39).controlSize(.small)
            } else if tab.loading { Spacer(); ProgressView(); Spacer() }
            else { ContentUnavailableView("Checkout unavailable",systemImage:"folder.badge.questionmark") }
        }.onChange(of:tab.findRequested,initial:true) {
            guard tab.findRequested else { return }
            tab.findRequested = false
            // The field is absent while a patch is open; focus it once the view has caught up.
            Task { @MainActor in searching = true }
        }
    }
    func branchMenu(_ ref:Reference?,placeholder:String,choice:Binding<String>) -> some View {
        BranchPicker(tab:tab,ref:ref,placeholder:placeholder,choice:choice)
    }
}

struct Details: View {
    @Bindable var tab: Session
    @State private var filter = ""
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:10) {
                if let c = tab.comparison, tab.selection == nil {
                    Text("Branch comparison").font(.subheadline).foregroundStyle(.secondary)
                    Text(c.source.short+" → "+c.target.short).font(.title3.bold())
                    Text("\(c.count) incoming commits · Since common base").foregroundStyle(.secondary)
                    Text("Source  \(c.source.oid.prefix(9))\nTarget  \(c.target.oid.prefix(9))\nBase    \(c.base.prefix(9))").font(.system(.caption,design:.monospaced))
                    Text("Uncommitted edits excluded").foregroundStyle(.secondary)
                } else if let commit = tab.selection {
                    HStack {
                        Text("Commit").foregroundStyle(.secondary)
                        Spacer()
                        Text(commit.id.prefix(9)).font(.system(.body,design:.monospaced))
                        Button("Copy hash",systemImage:"doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(commit.id,forType:.string)
                        }.buttonStyle(.plain).labelStyle(.iconOnly)
                    }
                    Text(commit.subject).font(.title3.weight(.semibold)).lineLimit(6).textSelection(.enabled)
                    Label(commit.author,systemImage:"person.circle")
                    Text(commit.date.formatted(date:.abbreviated,time:.standard)).foregroundStyle(.secondary)
                    if !commit.parents.isEmpty {
                        Text("Parents  "+commit.parents.map { String($0.prefix(7)) }.joined(separator:"  ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if commit.parents.count > 1 { Text("Changes from first parent").font(.caption) }
                } else { Text("Review").font(.headline) }
            }.padding(16).textSelection(.enabled)
            Divider()
            HStack {
                Text("Changed files").fontWeight(.semibold)
                Text(tab.reading ? "…" : String(tab.changes.count)).foregroundStyle(.secondary)
                Spacer()
                if tab.reading { DelayedProgress().controlSize(.small) }
            }.padding(.horizontal,15).frame(height:40)
            if tab.changes.count > 8 || !filter.isEmpty {
                TextField("Filter paths",text:$filter).textFieldStyle(.roundedBorder).padding(.horizontal,12)
            }
            List(selection:Binding<Data?>(get:{tab.file?.id},set:{ id in
                if let file = tab.changes.first(where: { $0.id == id }) { tab.show(file) }
            })) {
                ForEach(tab.changes.filter { filter.isEmpty || $0.path.localizedCaseInsensitiveContains(filter) }) { file in
                    HStack {
                        Text(file.status).font(.system(.caption,design:.monospaced,weight:.bold))
                            .foregroundStyle(file.status == "A" ? Color.green : file.status == "D" ? .red : .orange)
                        VStack(alignment:.leading,spacing:2) {
                            Text((file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                            let dir = (file.path as NSString).deletingLastPathComponent
                            if !dir.isEmpty { Text(dir).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                        }
                    }.padding(.vertical,4).help(file.path).tag(file.id)
                    .contextMenu { Button("Blame & History…") { tab.inspect(file) }.disabled(tab.slow || tab.reading) }
                }
            }.listStyle(.inset)
                // Not .disabled, which would dim the list on every quick load.
                .allowsHitTesting(!tab.reading)
                .onChange(of:tab.id) { filter = "" }
                .onChange(of:tab.comparison?.source) { filter = "" }
        }
    }
}

struct BranchPicker: View {
    let tab: Session
    let ref: Reference?
    let placeholder: String
    @Binding var choice: String
    @State private var showing = false
    @State private var query = ""
    @State private var found: (query:String,refs:[Reference])?
    @FocusState private var finding: Bool
    private struct Search: Equatable { let query:String; let branches:[Reference] }
    var body: some View {
        Button { query = ""; found = nil; showing = true } label: {
            HStack(spacing:5) {
                Image(systemName:"arrow.triangle.branch")
                Text(ref?.short ?? placeholder).lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.caption)
            }.frame(maxWidth:.infinity)
        }.frame(maxWidth:210).help(placeholder)
            .popover(isPresented:$showing) {
                VStack {
                    TextField("Find a branch",text:$query).textFieldStyle(.roundedBorder).focused($finding)
                        .onSubmit {
                            // Match the current query here; the listed results may lag behind typing.
                            guard !query.isEmpty, let first = tab.branches.first(where: { $0.matches(query) }) else { return }
                            choice = first.name
                            showing = false
                        }
                    let listed = query.isEmpty ? tab.branches : found?.refs ?? tab.branches
                    let first = !query.isEmpty && found?.query == query ? listed.first?.id : nil
                    List(listed) { item in
                        Button { choice = item.name; showing = false } label: {
                            HStack {
                                Image(systemName:item.remote ? "cloud" : "arrow.triangle.branch")
                                Text(item.short).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if item.name == choice { Image(systemName:"checkmark") }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(item.name)
                            .listRowBackground(item.id == first ? LeanBrand.accent.opacity(0.13) : Color.clear)
                    }
                }.padding(12).frame(width:345,height:340)
                    .onAppear { finding = true }
                    .task(id:Search(query:query,branches:tab.branches)) {
                        guard !query.isEmpty else { found = nil; return }
                        let query = query, branches = tab.branches
                        let refs = await Task.detached(priority:.userInitiated) { branches.filter { $0.matches(query) } }.value
                        if !Task.isCancelled { found = (query,refs) }
                    }
            }
    }
}

/// Stays invisible through fast loads so they do not flash a spinner.
struct DelayedProgress: View {
    var label:String?
    @State private var visible = false
    var body: some View {
        HStack(spacing:6) {
            ProgressView()
            if let label { Text(label).foregroundStyle(.secondary) }
        }.opacity(visible ? 1 : 0).accessibilityHidden(!visible)
            .task {
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                visible = true
            }
    }
}

/// Turns the icon while a refresh is slow. Replacing it with a spinner would resize the toolbar item.
private struct RefreshIcon: View {
    let loading: Bool
    @State private var slow = false
    var body: some View {
        Image(systemName:"arrow.clockwise").symbolEffect(.rotate,options:.repeat(.continuous),isActive:slow)
            .task(id:loading) {
                slow = false
                guard loading else { return }
                do { try await Task.sleep(for:.milliseconds(300)) } catch { return }
                slow = true
            }
    }
}
