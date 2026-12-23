import SwiftUI
import GitCore

struct ChangesPanel: View {
    let tab: Session
    @State private var showStash = false
    @FocusState private var listing: Bool
    private var working: WorkingChanges { tab.working }
    private var blocked: Bool { tab.slow || working.copy == nil }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Text("Changes").fontWeight(.semibold)
                Text(tab.repo.name+"  /  "+(working.copy?.branch.short ?? "…")).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                WorkBadge(badge:working.badge,files:false)
                Spacer()
                if (tab.busy != nil && tab.mergeProgress == nil) || (tab.busy == nil && working.reloading) { DelayedProgress(label:tab.busy).controlSize(.small) }
                Button("Reload",systemImage:"arrow.clockwise") { working.refresh(urgently:true) }.disabled(tab.slow)
                Button("Done") { tab.changesOpen = false }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal,12).frame(height:47)
            Divider()
            Banners(tab:tab,showsBusy:false)
            if let failure = working.failure { warning(failure) }
            if working.outdated { warning("Staged changes were updated. Review them again.") }
            if working.copy?.conflicts == true {
                HStack {
                    Text("Resolve the conflicts before staging or committing.")
                    Spacer()
                    Button("Resolve & Continue…") { tab.present(.resolution) }.disabled(tab.slow)
                }.padding(10).background(.orange.opacity(0.15))
            }
            HSplitView {
                files.frame(minWidth:250,idealWidth:290,maxWidth:460)
                // Spare width goes to the diff. Without a priority the list opens at its maximum.
                DiffPane(tab:tab).frame(minWidth:400,maxWidth:.infinity,maxHeight:.infinity).layoutPriority(1)
            }
            Divider()
            CommitBar(tab:tab)
        }.background(Color(nsColor:.windowBackgroundColor))
            // Arrow keys go straight to the files, once the list is in the window.
            .onAppear { Task { @MainActor in listing = true } }
    }

    private func warning(_ text:String) -> some View {
        Text(text).foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading).padding(10)
    }

    private var files: some View {
        VStack(spacing:0) {
            List(selection:Binding(get:{ working.selection },set:{ working.select($0) })) {
                if let copy = working.copy {
                    group(copy,false)
                    group(copy,true)
                }
            // Not .sidebar, where pressing a header, and so Stage All, folds the section.
            }.listStyle(.inset).focused($listing)
                .contextMenu(forSelectionType:Edit.ID.self) { ids in
                    let edits = working.copy?.edits.filter { ids.contains($0.id) } ?? []
                    ForEach([false,true],id:\.self) { staged in
                        let part = edits.filter { $0.staged == staged }
                        if !part.isEmpty {
                            Button(staged ? "Unstage" : "Stage") { working.move(part) }
                                .disabled(blocked || working.copy?.conflicts != false)
                        }
                    }
                }
                // Not .disabled, which would dim the list on every short write.
                .allowsHitTesting(tab.busy == nil)
            Divider()
            Button("Discarded Files",systemImage:"folder") { working.showDiscardedFiles() }
                .buttonStyle(.link).padding(.top,10).help("Show recovery copies in Finder")
                .disabled(tab.busy != nil)
            Button("Stash changes…",systemImage:"tray.and.arrow.down") { showStash = true }
                .disabled(blocked || working.copy?.edits.isEmpty != false || working.copy?.conflicts == true)
                .padding(10)
                .confirmationDialog("Save staged, unstaged and untracked work on this branch and clear the checkout?",isPresented:$showStash) {
                    Button("Save in Recovery") {
                        guard let copy = working.copy else { return }
                        tab.write("Saving work…") { try $0.stash(copy) }
                    }
                }
        }
    }

    private func group(_ copy:WorkingCopy,_ staged:Bool) -> some View {
        let edits = copy.edits.filter { $0.staged == staged }
        return Section {
            ForEach(edits) { edit in row(edit,copy.conflicts).tag(edit.id) }
        } header: {
            HStack {
                Text((staged ? "Staged" : "Changes")+" · \(edits.count)")
                Spacer()
                Button(staged ? "Unstage All" : "Stage All") { working.move(edits) }
                    .buttonStyle(.borderless).disabled(blocked || copy.conflicts || edits.isEmpty)
            }.padding(.trailing,8)
        }
    }

    private func row(_ edit:Edit,_ conflicts:Bool) -> some View {
        let action = edit.staged ? "Unstage" : "Stage"
        let letter = edit.status == "New" ? "N" : edit.status == "Conflict" ? "!" : edit.status
        let name = (edit.path as NSString).lastPathComponent, dir = (edit.path as NSString).deletingLastPathComponent
        return HStack {
            Text(letter).font(.system(.caption,design:.monospaced,weight:.bold))
                .foregroundStyle(edit.status == "A" || edit.status == "New" ? Color.green : edit.status == "D" ? .red : .orange)
                .accessibilityLabel(edit.status).help(edit.status)
            VStack(alignment:.leading,spacing:2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                if !dir.isEmpty { Text(dir).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer()
            Button(action+" "+edit.path,systemImage:edit.staged ? "minus" : "plus") { working.move([edit]) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help(action).disabled(conflicts)
        }.padding(.vertical,4).help(edit.path)
    }
}

private struct DiscardRequest: Identifiable {
    let id = UUID()
    let copy:WorkingCopy
    let preview:EditPreview
    let hunk:Int?

    var title:String {
        if let hunk { return "Discard hunk \(hunk+1)?" }
        switch preview.edit.status {
        case "New": return "Move new file to Discarded Files?"
        case "D": return "Restore deleted file?"
        default: return "Discard unstaged changes to this file?"
        }
    }
    var message:String {
        let scope = copy.branch.short+"\n"+preview.edit.path+"\n\n"
        if preview.edit.status == "D" { return scope+"Restore the file from the index. Staged changes stay intact." }
        let detail = hunk.map { preview.hunks[$0]+"\n\n" } ?? ""
        return scope+detail+"Staged changes stay intact. You can recover the current file from Discarded Files."
    }
}

private struct DiffPane: View {
    @State private var discard: DiscardRequest?
    let tab: Session
    private var working: WorkingChanges { tab.working }
    private var blocked: Bool { tab.slow }
    private var selected: [Edit] { working.copy?.edits.filter { working.selection.contains($0.id) } ?? [] }
    private var conflicts: Bool { working.copy?.conflicts != false }

    var body: some View {
        VStack(spacing:0) {
            if working.showingStaged { staged }
            else if working.selection.count > 1 { several }
            else { single }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .alert(item:$discard) { request in
                let restore = request.preview.edit.status == "D"
                return Alert(title:Text(request.title),message:Text(verbatim:request.message),
                             primaryButton:.destructive(Text(restore ? "Restore" : "Discard")) {
                                 working.discard(request.copy,preview:request.preview,hunk:request.hunk)
                             },secondaryButton:.cancel())
            }
    }

    private func requestDiscard(_ preview:EditPreview,hunk:Int? = nil) {
        guard let copy = working.copy, working.selection == [preview.edit.id], tab.busy == nil else { return }
        discard = DiscardRequest(copy:copy,preview:preview,hunk:hunk)
    }

    private func header<Actions:View>(_ title:String,@ViewBuilder _ actions:() -> Actions) -> some View {
        VStack(spacing:0) {
            HStack {
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                actions()
            }.padding(.horizontal,12).frame(height:47)
            Divider()
        }
    }

    private var empty: some View {
        ContentUnavailableView(working.copy?.edits.isEmpty == true ? "Working tree clean" : "Select a change",
                               systemImage:"doc.text.magnifyingglass").frame(maxHeight:.infinity)
    }

    @ViewBuilder private var staged: some View {
        header(working.reviewing ? "Staged changes · Ready to commit" : "Staged changes") {}
        if working.copy?.stagedPatchComplete == false {
            Text("The staged patch is too large to review here. Unstage files or commit in Git.")
                .foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading).padding(10)
        }
        if working.copy?.stagedPatch.isEmpty != false { empty }
        else { PatchText(patch:working.staged) }
    }

    @ViewBuilder private var several: some View {
        let title = "\(working.selection.count) files selected"
        header(title) {}
        ContentUnavailableView {
            Label(title,systemImage:"doc.on.doc")
        } actions: {
            ForEach([false,true],id:\.self) { staged in
                let part = selected.filter { $0.staged == staged }
                if !part.isEmpty {
                    Button((staged ? "Unstage " : "Stage ")+"\(part.count) "+(part.count == 1 ? "File" : "Files")) { working.move(part) }
                        .buttonStyle(.borderedProminent).disabled(blocked || conflicts)
                }
            }
        }.frame(maxHeight:.infinity)
    }

    @ViewBuilder private var single: some View {
        let shown = working.shown
        // A file that cannot be previewed can still be staged whole.
        let edit = shown?.edit ?? (working.previewFailure == nil ? nil : selected.first)
        header(edit?.path ?? (working.selection.isEmpty ? "Select a file" : "")) {
            if let edit, !conflicts {
                if let shown, shown.canDiscard {
                    Button(shown.edit.status == "D" ? "Restore File…" : "Discard File…") { requestDiscard(shown) }
                        .disabled(tab.busy != nil || working.selection != [shown.edit.id])
                        .help("Discard only unstaged changes to this file")
                }
                Button(edit.staged ? "Unstage File" : "Stage File") { working.move([edit]) }
                    .buttonStyle(.borderedProminent).disabled(blocked)
            }
        }
        if let shown, !shown.diff.isEmpty {
            let verb = shown.edit.staged ? "Unstage" : "Stage"
            PatchText(patch:shown.patch,
                      lineTitle:verb+" Line",applyLine:conflicts || !shown.allowsLines ? nil : { working.move([shown.edit],line:$0) },
                      hunkTitle:verb+" Hunk",applyHunk:conflicts || shown.hunks.isEmpty ? nil : { working.move([shown.edit],hunk:$0) },
                      discardHunk:conflicts || !shown.canDiscard ? nil : { requestDiscard(shown,hunk:$0) })
                .id(shown.edit.id).allowsHitTesting(tab.busy == nil)
        } else if let failure = working.previewFailure {
            ContentUnavailableView("Preview unavailable",systemImage:"doc.text.magnifyingglass",description:Text(failure))
        } else if working.selection.isEmpty || shown != nil { empty }
        else { Spacer() }
        if let shown, !conflicts {
            Divider()
            if !shown.hunks.isEmpty {
                HStack {
                    Picker("Hunk",selection:Bindable(working).hunk) {
                        ForEach(Array(shown.hunks.enumerated()),id:\.offset) { i,title in
                            Text("\(i+1)  "+title).tag(i)
                        }
                    }.lineLimit(1)
                    if shown.canDiscard {
                        Button("Discard Hunk…") { requestDiscard(shown,hunk:working.hunk) }
                    }
                    Button(shown.edit.staged ? "Unstage Hunk" : "Stage Hunk") { working.move([shown.edit],hunk:working.hunk) }
                }.padding(10).disabled(blocked)
            } else {
                Text("Partial staging supports ordinary text edits with up to 500 hunks.")
                    .font(.caption).foregroundStyle(.secondary).padding(9)
            }
        }
    }
}

/// Separate from the panel so that typing a message does not re-evaluate the file list and diff.
private struct CommitBar: View {
    @Bindable var tab: Session
    @State private var confirmingAmend = false
    var body: some View {
        let working = tab.working, copy = working.copy, reviewing = working.reviewing
        let blocked = tab.slow || copy == nil
        HStack(spacing:14) {
            Menu {
                Button("Amend Last Commit…") { confirmingAmend = true }
                    .disabled(blocked || copy?.conflicts != false || copy?.stagedPatchComplete != true ||
                              (copy?.stagedPatch.isEmpty == false && !reviewing) ||
                              tab.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Divider()
                Section("Reuse message") {
                    ForEach(working.messages.indices,id:\.self) { i in
                        Button(String(working.messages[i].prefix(52))) { tab.draft = working.messages[i] }
                    }
                }
            } label: { Image(systemName:"clock.arrow.circlepath") }
                .fixedSize().help("Recent messages and amend").disabled(blocked)
                .confirmationDialog("Replace the last commit on "+(copy?.branch.short ?? "")+" ("+String((copy?.branch.oid ?? "").prefix(9))+")?",isPresented:$confirmingAmend) {
                    Button("Amend Locally",role:.destructive) { working.commit(true) }
                } message: { Text("Use the draft and staged changes. This rewrites the commit ID. Avoid amending published commits. A recovery ref will preserve the old tip.") }
            TextField("Commit message",text:$tab.draft,axis:.vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5).disabled(blocked)
            // ⌘↩ reviews first and commits on the second press.
            Button("Review Staged") { working.review() }.disabled(blocked || reviewing || copy?.conflicts != false || copy?.stagedPatch.isEmpty != false)
                .keyboardShortcut(reviewing ? nil : KeyboardShortcut(.return,modifiers:.command))
                .help("Review staged changes ⌘↩")
            Button("Commit Staged") {
                // Holding ⌘↩ must not run straight from the review into the commit.
                if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
                working.commit(false)
            }.buttonStyle(.borderedProminent)
                .disabled(blocked || !reviewing || copy?.conflicts != false || copy?.stagedPatchComplete != true ||
                          copy?.stagedPatch.isEmpty != false || tab.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(reviewing ? KeyboardShortcut(.return,modifiers:.command) : nil)
                .help("Commit staged changes ⌘↩")
        }.padding()
    }
}

private struct PatchText: View {
    let patch: Patch
    var lineTitle = ""
    var applyLine: ((Int)->Void)?
    var hunkTitle = ""
    var applyHunk: ((Int)->Void)?
    var discardHunk: ((Int)->Void)?
    var body: some View {
        GeometryReader { pane in
            ScrollView([.vertical,.horizontal]) {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(patch.lines.indices,id:\.self) { i in
                        let line = patch.lines[i]
                        HStack(spacing:2) {
                            if let applyLine {
                                if i > patch.firstHunk && (line.first == "+" || line.first == "-") {
                                    Button(lineTitle,systemImage:lineTitle == "Stage Line" ? "plus.circle" : "minus.circle") { applyLine(i) }
                                        .buttonStyle(.borderless).labelStyle(.iconOnly).help(lineTitle).frame(width:22)
                                } else { Color.clear.frame(width:22) }
                            }
                            Text(verbatim:line).font(.system(size:12,design:.monospaced))
                            .fixedSize().textSelection(.enabled).padding(.horizontal,10)
                            if let applyHunk, line.hasPrefix("@@ "), let hunk = patch.hunkRows.firstIndex(of:i) {
                                Button(hunkTitle) { applyHunk(hunk) }.buttonStyle(.borderless).controlSize(.small)
                                if let discardHunk {
                                    Button("Discard Hunk…") { discardHunk(hunk) }
                                        .buttonStyle(.borderless).controlSize(.small).padding(.leading,8)
                                }
                            }
                        }.frame(height:19)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .background(line.hasPrefix("+") ? Color.green.opacity(0.13) : line.hasPrefix("-") ?
                                        Color.red.opacity(0.13) : line.hasPrefix("@@") ? LeanBrand.accent.opacity(0.12) : .clear)
                    }
                }.frame(minWidth:pane.size.width,minHeight:pane.size.height,alignment:.topLeading)
            }
        }
    }
}
