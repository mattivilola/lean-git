import SwiftUI
import GitCore

struct ResolutionPanel: View {
    let tab: Session
    @State private var state:ProgressState?
    @State private var file:ConflictFile?
    @State private var result = ""
    @State private var base = false
    @State private var blocks: [ConflictBlock]? = []
    @State private var index = 0
    @State private var revision = 0
    @State private var scanned = -1
    @State private var controller = ResultEditor()
    @State private var whole = false
    @State private var revealNext = false

    private func edit(_ value:String) {
        result = value
        revision += 1
    }
    private var block:ConflictBlock? {
        guard let blocks, blocks.indices.contains(index) else { return nil }
        return blocks[index]
    }
    private func choose(_ side:ConflictBlock.Choice) {
        guard scanned == revision, let block, let editor = controller.view,
              editor.string.utf8.elementsEqual(result.utf8) else { return }
        revealNext = true
        editor.window?.makeFirstResponder(editor)
        editor.breakUndoCoalescing()
        editor.insertText(block.replacement(side),replacementRange:block.range)
        editor.breakUndoCoalescing()
        controller.history.setActionName("Resolve Conflict")
    }
    private func jump(_ delta:Int) {
        guard let blocks, blocks.indices.contains(index+delta), scanned == revision else { return }
        index += delta
        controller.highlight(blocks[index].range,reveal:true)
    }
    @State private var failure:String?
    @State private var working = false
    @State private var confirmAbort = false
    @State private var pending:Replacement?
    private struct Replacement:Identifiable {
        let id = UUID()
        let action: () -> Void
    }
    private var modified:Bool { file.map { !$0.working.utf8.elementsEqual(result.utf8) } ?? false }
    private func replace(_ action:@escaping () -> Void) {
        if modified { pending = Replacement(action:action) } else { action() }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                LeanMark(size:30)
                Text(state?.action?.rawValue ?? "Resolve conflicts").font(.title2.bold())
                Text(tab.repo.name).foregroundStyle(.secondary)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Reload") { replace { load() } }
                Button("Close") { replace { tab.sheet = nil } }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if let state, state.ongoing {
                HStack(spacing:16) {
                    VStack(alignment:.leading) {
                        Text("Unresolved · \(state.files.count)").font(.headline)
                        ScrollView {
                            VStack(alignment:.leading,spacing:4) {
                                ForEach(state.files,id:\.utf8Data) { name in
                                    Button { replace { load(name) } } label: {
                                        Text(name).lineLimit(2).truncationMode(.middle).padding(6)
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                            .background(file?.path == name ? LeanBrand.accent.opacity(0.16) : .clear,in:.rect(cornerRadius:5))
                                    }.buttonStyle(.plain).help(name)
                                }
                                Divider()
                                Text("Index").font(.headline)
                                ForEach(state.staged) { item in
                                    Text(item.status+"  "+item.path).lineLimit(2).truncationMode(.middle).help(item.path)
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }.frame(width:190)
                    Divider()
                    if let file { editor(file,state.action == .rebase) }
                    else if state.files.isEmpty {
                        Text("No unresolved files. Review all index entries before continuing. Git will include staged changes.")
                            .frame(maxWidth:.infinity)
                    } else {
                        Text("Select a text file or resolve it externally, then reload.").frame(maxWidth:.infinity)
                    }
                }
                Divider()
                if let backup = state.backup {
                    Text("Original tip   "+backup).font(.caption.monospaced()).textSelection(.enabled)
                } else {
                    Text("Finish or abort this operation in Git. Lean Git can only resume operations it started and still recognizes.")
                }
                HStack {
                    if state.backup != nil {
                        Button("Abort…",role:.destructive) { confirmAbort = true }
                    }
                    Spacer()
                    if let file {
                        Button("Save & Stage File") { load(staging:file) }.buttonStyle(.borderedProminent)
                            .disabled(scanned != revision || blocks?.isEmpty != true)
                    } else if state.backup != nil && state.files.isEmpty {
                        Button("Continue "+(state.action?.rawValue ?? "")) {
                            tab.write("Continuing…") { try $0.finishHistory(state,abort:false) }
                        }.buttonStyle(.borderedProminent)
                    }
                }
            } else {
                Spacer()
                if !working && failure == nil { Text("No paused operation or unresolved files.").frame(maxWidth:.infinity) }
                Spacer()
            }
            if let failure { Text(failure).foregroundStyle(.orange).textSelection(.enabled) }
        }.padding(18).frame(width:940,height:580).disabled(working)
            .interactiveDismissDisabled(working || modified)
            .onAppear { load() }
            .task(id:revision) {
                let text = result
                let token = revision
                // Coalesce typing before scanning large files. A pending scan disables staging and choices.
                if text.utf8.count > 65536 {
                    do { try await Task.sleep(for:.milliseconds(90)) } catch { return }
                }
                let parsed = await Task.detached(priority:.userInitiated) { ConflictBlock.parse(text) }.value
                guard !Task.isCancelled, token == revision else { return }
                blocks = parsed
                index = max(0,min(index,(parsed?.count ?? 0)-1))
                scanned = token
                controller.highlight(block?.range,reveal:revealNext)
                revealNext = false
            }
            .alert("Abort this operation?",isPresented:$confirmAbort) {
                Button("Cancel",role:.cancel) {}
                Button("Abort",role:.destructive) {
                    guard let state else { return }
                    tab.write("Aborting…") { try $0.finishHistory(state,abort:true) }
                }
            } message: { Text("Git may discard staged changes and manual resolutions, including edits made outside Lean Git. Save any work you need first.") }
            .alert(item:$pending) { item in
                Alert(title:Text("Replace unsaved result?"),message:Text("Your edits in this panel will be lost."),
                      primaryButton:.destructive(Text("Discard Edits"),action:item.action),secondaryButton:.cancel())
            }
    }
    func editor(_ file:ConflictFile,_ rebase:Bool) -> some View {
        let left = rebase ? "New base + replayed" : "Current"
        let right = rebase ? "Commit being replayed" : "Incoming"
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(file.path).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if block != nil { Toggle("Whole file",isOn:$whole) }
                Toggle("Show base",isOn:$base).disabled(whole || block == nil ? file.base == nil : block?.ancestor == nil)
            }
            if let block, !whole {
                HStack {
                    if base, let ancestor = block.ancestor { version("Base",ancestor,entire:false) }
                    else {
                        ConflictSides(block:block,leftTitle:left,rightTitle:right)
                    }
                }.id(index)
                HStack {
                    Button("Previous conflict",systemImage:"chevron.left") { jump(-1) }
                        .keyboardShortcut(.upArrow,modifiers:[.command,.option])
                        .help("Previous conflict (⌥⌘↑)").labelStyle(.iconOnly).disabled(index == 0)
                    Text("\(index+1) of \(blocks?.count ?? 0)").monospacedDigit()
                    Button("Next conflict",systemImage:"chevron.right") { jump(1) }
                        .keyboardShortcut(.downArrow,modifiers:[.command,.option])
                        .help("Next conflict (⌥⌘↓)").labelStyle(.iconOnly).disabled(index+1 >= (blocks?.count ?? 0))
                    Spacer()
                    Group {
                        Button(rebase ? "Use new base" : "Use current") { choose(.current) }
                            .keyboardShortcut("1",modifiers:[.command,.option]).help("Take the left side (⌥⌘1)")
                        Button(rebase ? "Use replayed" : "Use incoming") { choose(.incoming) }
                            .keyboardShortcut("2",modifiers:[.command,.option]).help("Take the right side (⌥⌘2)")
                        Button("Use both") { choose(.both) }
                            .keyboardShortcut("3",modifiers:[.command,.option]).help("Insert left, then right (⌥⌘3)")
                    }.disabled(base && block.ancestor != nil)
                }.disabled(scanned != revision)
            } else {
                HStack {
                    if base, let ancestor = file.base { version("Base",ancestor) }
                    else {
                        version(left,file.ours)
                        version(right,file.theirs)
                    }
                }
            }
            HStack {
                Text("Result").font(.headline)
                if let blocks {
                    Text(blocks.isEmpty ? "No markers left. Review before staging." : "\(blocks.count) unresolved")
                        .foregroundStyle(.secondary)
                } else { Text("Check incomplete markers in the editor.").foregroundStyle(.orange) }
                Spacer()
                Button("Undo",systemImage:"arrow.uturn.backward") { controller.history.undo() }
                    .disabled(!controller.history.canUndo)
                Button("Reset to disk") { replace { edit(file.working) } }
            }
            ResolutionText(text:Binding(get:{ result },set:edit),controller:controller).id(file.path.utf8Data)
                .border(Color.secondary.opacity(0.2))
        }
    }
    func version(_ title:String,_ content:String?,entire:Bool = true) -> some View {
        VStack(alignment:.leading) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                if entire {
                    Button("Use entire file") { if let content { replace { edit(content) } } }.disabled(content == nil)
                } else if content?.isEmpty == true { Text("Empty side").foregroundStyle(.secondary) }
            }
            ScrollView([.vertical,.horizontal]) {
                Text(verbatim:content ?? "File absent").font(.system(size:12,design:.monospaced)).textSelection(.enabled).padding(6)
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(.quaternary.opacity(0.4))
        }
    }
    func load(_ name:String? = nil,staging:ConflictFile? = nil) {
        guard !working, tab.busy == nil else { return }
        working = true
        tab.busy = staging == nil ? "Reading conflicts…" : "Staging resolution…"
        failure = nil
        let text = result
        Task {
            defer { working = false; tab.busy = nil; if staging != nil { tab.refresh() } }
            do {
                let current = try await Task.detached(priority:.userInitiated) { [repo=tab.repo] in
                    if let staging { try repo.resolve(staging,result:text) }
                    return try repo.progress()
                }.value
                state = current
                file = nil
                controller.history.removeAllActions()
                index = 0
                whole = false
                blocks = []
                edit("")
                base = false
                guard let path = name ?? current.files.first else { return }
                let loaded = try await Task.detached(priority:.userInitiated) { [repo=tab.repo] in
                    try repo.conflict(path,state:current)
                }.value
                file = loaded
                revealNext = true
                edit(loaded.working)
            } catch { failure = error.localizedDescription }
        }
    }
}

private extension String {
    var utf8Data: Data { Data(utf8) }
}

// Keep code literal. AppKit's prose substitutions can otherwise change quotes and dashes.
@MainActor private final class ResultEditor {
    weak var view:NSTextView?
    let history = UndoManager()

    func highlight(_ range:NSRange?, reveal:Bool) {
        guard let view, let layout = view.layoutManager else { return }
        let length = view.string.utf16.count
        layout.removeTemporaryAttribute(.backgroundColor,forCharacterRange:NSRange(location:0,length:length))
        guard let range, NSMaxRange(range) <= length else { return }
        layout.addTemporaryAttribute(.backgroundColor,value:LeanBrand.cobalt.withAlphaComponent(0.11),forCharacterRange:range)
        if reveal { view.scrollRangeToVisible(NSRange(location:range.location,length:1)) }
    }
}

private struct ResolutionText: NSViewRepresentable {
    @Binding var text:String
    let controller:ResultEditor
    @MainActor final class Coordinator:NSObject,NSTextViewDelegate {
        var binding:Binding<String>
        let history:UndoManager
        init(_ value:Binding<String>,_ history:UndoManager) { binding = value; self.history = history }
        func undoManager(for view:NSTextView) -> UndoManager? { history }
        func textDidChange(_ notification:Notification) {
            if let editor = notification.object as? NSTextView { binding.wrappedValue = editor.string }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($text,controller.history) }
    func makeNSView(context:Context) -> NSScrollView {
        let view = NSTextView.scrollableTextView()
        guard let editor = view.documentView as? NSTextView else { return view }
        controller.view = editor
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.allowsUndo = true
        editor.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        editor.setAccessibilityLabel("Resolved file contents")
        editor.string = text
        editor.delegate = context.coordinator
        return view
    }
    func updateNSView(_ view:NSScrollView,context:Context) {
        context.coordinator.binding = $text
        guard let editor = view.documentView as? NSTextView, !editor.string.utf8.elementsEqual(text.utf8) else { return }
        editor.string = text
        controller.history.removeAllActions()
    }
}
