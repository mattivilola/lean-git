import SwiftUI
import GitCore

struct ChangesPanel: View {
    @Bindable var tab: Session
    @State private var copy: WorkingCopy?
    @State private var selected: EditPreview?
    @State private var hunk = 0
    @State private var messages:[String] = []
    @State private var staged = Patch()
    @State private var failure: String?
    @State private var reviewing = false
    @State private var showStash = false
    @State private var loading = false
    private var blocked: Bool { loading || tab.busy != nil }
    // A visible preview is not permission to commit. Only Review Staged arms the shortcut.
    private var showingStaged: Bool {
        reviewing || (selected == nil && copy?.stagedPatch.isEmpty == false && copy?.conflicts == false && failure == nil)
    }
    private var patch: Patch { showingStaged ? staged : selected?.patch ?? Patch() }
    private var noPatch: Bool { (showingStaged ? copy?.stagedPatch : selected?.diff)?.isEmpty != false }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                LeanMark(size:30)
                VStack(alignment:.leading) {
                    Text("Changes").font(.title2.bold())
                    Text(tab.repo.name+"  /  "+(copy?.branch.short ?? "…")).foregroundStyle(.secondary)
                }
                Spacer()
                if blocked { ProgressView().controlSize(.small) }
                Button("Reload",systemImage:"arrow.clockwise") { reload() }.disabled(blocked)
                Button("Done") { tab.sheet = nil }.disabled(blocked).keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            if let failure {
                Text(failure).foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }
            if let copy, copy.conflicts {
                Text("Close this panel and choose Repository → Resolve & Continue to review the conflicts.")
                    .frame(maxWidth:.infinity,alignment:.leading).padding(10).background(.orange.opacity(0.15))
            }
            HStack(spacing:0) {
                VStack(spacing:0) {
                    List {
                        if let copy {
                            group(copy,false)
                            group(copy,true)
                        }
                    }.listStyle(.sidebar)
                    Divider()
                    Button("Stash changes…",systemImage:"tray.and.arrow.down") { showStash = true }
                        .disabled(blocked || copy?.edits.isEmpty != false || copy?.conflicts == true)
                        .padding(10)
                        .confirmationDialog("Save staged, unstaged and untracked work on this branch and clear the checkout?",isPresented:$showStash) {
                            Button("Save in Recovery") {
                                guard let copy else { return }
                                tab.write("Saving work…") { try $0.stash(copy) }
                            }
                        }
                }.frame(width:260)
                Divider()
                VStack(spacing:0) {
                    HStack {
                        Text(reviewing ? "Staged changes · Ready to commit" : showingStaged ? "Staged changes" : selected?.edit.path ?? "Select a file")
                            .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if let selected, !reviewing, let copy, !copy.conflicts {
                            Button(selected.edit.staged ? "Unstage File" : "Stage File") { stage(copy,selected,nil) }
                                .buttonStyle(.borderedProminent).disabled(blocked || selected.diff.isEmpty)
                        }
                    }.padding(12)
                    Divider()
                    if noPatch {
                        ContentUnavailableView(copy?.edits.isEmpty == true ? "Working tree clean" : "Select a change",
                                               systemImage:"doc.text.magnifyingglass")
                    } else {
                        if !reviewing, let copy, let selected, !copy.conflicts, selected.allowsLines {
                            PatchText(patch:patch,stageTitle:selected.edit.staged ? "Unstage Line" : "Stage Line") {
                                stage(copy,selected,nil,line:$0)
                            }.id(selected.edit.id).disabled(blocked)
                        } else { PatchText(patch:patch) }
                    }
                    if let selected, !reviewing, let copy, !copy.conflicts {
                        Divider()
                        if !selected.hunks.isEmpty {
                            HStack {
                                Picker("Hunk",selection:$hunk) {
                                    ForEach(Array(selected.hunks.enumerated()),id:\.offset) { i,title in
                                        Text("\(i+1)  "+title).tag(i)
                                    }
                                }.lineLimit(1)
                                Button(selected.edit.staged ? "Unstage Hunk" : "Stage Hunk") { stage(copy,selected,hunk) }
                            }.padding(10).disabled(blocked)
                        } else {
                            Text("Partial staging supports ordinary text edits with up to 500 hunks.")
                                .font(.caption).foregroundStyle(.secondary).padding(9)
                        }
                    }
                }
            }
            Divider()
            CommitBar(tab:tab,copy:copy,messages:messages,blocked:blocked,reviewing:$reviewing) { commit($0) }
        }.frame(width:915,height:570).interactiveDismissDisabled(blocked).onAppear { reload() }
    }

    func group(_ copy:WorkingCopy,_ staged:Bool) -> some View {
        let edits = copy.edits.filter { $0.staged == staged }
        return Section((staged ? "Staged" : "Changes")+" · \(edits.count)") {
            ForEach(edits) { edit in
                Button {
                    run { try $0.preview(edit,in:copy) } done: { result in
                        reviewing = false
                        selected = result
                        hunk = 0
                    }
                } label: {
                    HStack {
                        Text(edit.status).font(.caption.bold()).foregroundStyle(staged ? Color.green : Color.secondary)
                        Text(edit.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                    }.padding(.vertical,4).contentShape(Rectangle())
                }.help(edit.path).buttonStyle(.plain).disabled(blocked)
                    .listRowBackground(!reviewing && selected?.edit == edit ? LeanBrand.accent.opacity(0.15) : Color.clear)
            }
        }
    }

    func run<T:Sendable>(_ body:@escaping @Sendable (Repository) throws -> T, done:@escaping @MainActor (T)->Void) {
        guard !blocked else { return }
        loading = true
        tab.busy = "Reading changes…"
        failure = nil
        Task { @MainActor in
            defer { loading = false; tab.busy = nil }
            do { done(try await Task.detached(priority:.userInitiated) { [repo=tab.repo] in try body(repo) }.value) }
            catch { failure = error.localizedDescription; reviewing = false; selected = nil }
        }
    }

    func commit(_ amend:Bool) {
        guard let copy else { return }
        let message = tab.draft
        run { try $0.commit(copy,message:message,amend:amend) } done: { id in
            tab.notice = (amend ? "Amended " : "Committed ")+String(id.prefix(9))
            tab.draft = ""
            tab.sheet = nil
            tab.afterWrite = true
            tab.refresh()
        }
    }

    func reload() {
        run { repo in
            let current = try repo.workingCopy()
            return (current,(try? repo.recentMessages(current.branch)) ?? [],Patch(current.stagedPatch))
        } done: { value in
            let result = value.0
            messages = value.1
            copy = result
            staged = value.2
            selected = nil
            reviewing = false
        }
    }
    func stage(_ copy:WorkingCopy,_ preview:EditPreview,_ hunk:Int?,line:Int? = nil) {
        run { repo in
            let current = try repo.changeIndex(copy,preview:preview,hunk:hunk,line:line)
            return (current,Patch(current.stagedPatch))
        } done: { (self.copy,staged) = $0; selected = nil; reviewing = false }
    }
}

/// Separate from the panel so that typing a message does not re-evaluate the file list and diff.
private struct CommitBar: View {
    @Bindable var tab: Session
    let copy: WorkingCopy?
    let messages: [String]
    let blocked: Bool
    @Binding var reviewing: Bool
    let commit: (Bool)->Void
    @State private var confirmingAmend = false
    var body: some View {
        HStack(spacing:14) {
            Menu {
                Button("Amend Last Commit…") { confirmingAmend = true }
                    .disabled(blocked || copy?.conflicts != false || (copy?.stagedPatch.isEmpty == false && !reviewing) ||
                              tab.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Divider()
                Section("Reuse message") {
                    ForEach(messages.indices,id:\.self) { i in
                        Button(String(messages[i].prefix(52))) { tab.draft = messages[i] }
                    }
                }
            } label: { Image(systemName:"clock.arrow.circlepath") }
                .fixedSize().help("Recent messages and amend").disabled(blocked)
                .confirmationDialog("Replace the last commit on "+(copy?.branch.short ?? "")+" ("+String((copy?.branch.oid ?? "").prefix(9))+")?",isPresented:$confirmingAmend) {
                    Button("Amend Locally",role:.destructive) { commit(true) }
                } message: { Text("Use the draft and staged changes. This rewrites the commit ID. Avoid amending published commits. A recovery ref will preserve the old tip.") }
            TextField("Commit message",text:$tab.draft,axis:.vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5).disabled(blocked)
            // ⌘↩ reviews first and commits on the second press.
            Button("Review Staged") { reviewing = true }.disabled(blocked || reviewing || copy?.conflicts != false || copy?.stagedPatch.isEmpty != false)
                .keyboardShortcut(reviewing ? nil : KeyboardShortcut(.return,modifiers:.command))
                .help("Review staged changes ⌘↩")
            Button("Commit Staged") {
                // Holding ⌘↩ must not run straight from the review into the commit.
                if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
                commit(false)
            }.buttonStyle(.borderedProminent)
                .disabled(blocked || !reviewing || copy?.conflicts != false ||
                          copy?.stagedPatch.isEmpty != false || tab.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(reviewing ? KeyboardShortcut(.return,modifiers:.command) : nil)
                .help("Commit staged changes ⌘↩")
        }.padding()
    }
}

private struct PatchText: View {
    let patch: Patch
    var stageTitle:String?
    var apply: ((Int)->Void)?
    var body: some View {
        ScrollView([.vertical,.horizontal]) {
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(patch.lines.indices,id:\.self) { i in
                    let line = patch.lines[i]
                    HStack(spacing:2) {
                        if let stageTitle, let apply {
                            if i > patch.firstHunk && (line.first == "+" || line.first == "-") {
                                Button(stageTitle,systemImage:stageTitle == "Stage Line" ? "plus.circle" : "minus.circle") { apply(i) }
                                    .buttonStyle(.borderless).labelStyle(.iconOnly).help(stageTitle).frame(width:22)
                            } else { Color.clear.frame(width:22) }
                        }
                        Text(verbatim:line).font(.system(size:12,design:.monospaced))
                        .fixedSize().textSelection(.enabled).padding(.horizontal,10)
                    }.frame(height:19)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .background(line.hasPrefix("+") ? Color.green.opacity(0.13) : line.hasPrefix("-") ?
                                    Color.red.opacity(0.13) : line.hasPrefix("@@") ? LeanBrand.accent.opacity(0.12) : .clear)
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
}
