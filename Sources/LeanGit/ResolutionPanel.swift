import SwiftUI
import GitCore

struct ResolutionPanel: View {
    let tab: Session
    @State private var state:ProgressState?
    @State private var file:ConflictFile?
    @State private var result = ""
    @State private var base = false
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
        VStack(alignment:.leading) {
            HStack {
                Text(file.path).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Toggle("Show base",isOn:$base).disabled(file.base == nil)
            }
            HStack {
                if base, let ancestor = file.base { version("Base",ancestor) }
                else {
                    version(rebase ? "New base + replayed" : "Current",file.ours)
                    version(rebase ? "Commit being replayed" : "Incoming",file.theirs)
                }
            }
            HStack {
                Text("Result").font(.headline)
                Text("Edit the working copy below or use a whole version.").foregroundStyle(.secondary)
                Spacer()
                Button("Reset to disk") { replace { result = file.working } }
            }
            ResolutionText(text:$result).id(file.path.utf8Data)
                .border(Color.secondary.opacity(0.2))
        }
    }
    func version(_ title:String,_ content:String?) -> some View {
        VStack(alignment:.leading) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                Button("Use entire file") { if let content { replace { result = content } } }.disabled(content == nil)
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
                result = ""
                base = false
                guard let path = name ?? current.files.first else { return }
                let loaded = try await Task.detached(priority:.userInitiated) { [repo=tab.repo] in
                    try repo.conflict(path,state:current)
                }.value
                file = loaded
                result = loaded.working
            } catch { failure = error.localizedDescription }
        }
    }
}

private extension String {
    var utf8Data: Data { Data(utf8) }
}

// Keep code literal. AppKit's prose substitutions can otherwise change quotes and dashes.
private struct ResolutionText: NSViewRepresentable {
    @Binding var text:String
    @MainActor final class Coordinator:NSObject,NSTextViewDelegate {
        var binding:Binding<String>
        init(_ value:Binding<String>) { binding = value }
        func textDidChange(_ notification:Notification) {
            if let editor = notification.object as? NSTextView { binding.wrappedValue = editor.string }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeNSView(context:Context) -> NSScrollView {
        let view = NSTextView.scrollableTextView()
        guard let editor = view.documentView as? NSTextView else { return view }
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
        editor.undoManager?.removeAllActions(withTarget:editor)
    }
}
