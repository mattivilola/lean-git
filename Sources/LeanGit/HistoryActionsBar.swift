import SwiftUI
import GitCore

enum BranchAction { case merge, compare }

struct HistoryActionsBar: View {
    @Bindable var tab: Session

    var body: some View {
        HStack(spacing:8) {
            if tab.branchAction != nil || tab.comparison != nil {
                branchActions
            } else {
                ViewThatFits(in:.horizontal) {
                    shortcuts.labelStyle(.titleAndIcon).fixedSize()
                    shortcuts.labelStyle(.titleOnly).fixedSize()
                    shortcuts.labelStyle(.iconOnly)
                }
                Spacer(minLength:0)
                more
            }
        }
        .padding(.horizontal,12).frame(height:47)
    }

    private var shortcuts: some View {
        HStack(spacing:8) {
            Button("Merge…",systemImage:"arrow.triangle.merge") { tab.chooseBranches(.merge) }
                .help("Choose branches for Merge & Push · Preview directly with ⇧⌘M")
            Button("Compare…",systemImage:"arrow.left.arrow.right") { tab.chooseBranches(.compare) }
                .help("Choose branches to compare · Compare directly with ⌘K")
            Divider().frame(height:17).padding(.horizontal,4)
            ForEach([LocalAction.pick, .revert],id:\.self) { action in
                Button(action.rawValue+"…",systemImage:action == .pick ? "arrow.down.to.line" : "arrow.uturn.backward") {
                    tab.previewHistory(action)
                }
                .disabled(tab.currentBranch == nil || tab.selection?.parents.count ?? 2 > 1 || tab.paused)
                .help(action.rawValue+" the selected commit · Select a non-merge commit on a branch")
            }
        }
        .disabled(tab.snapshot == nil || tab.slow)
    }

    @ViewBuilder private var branchActions: some View {
        Button("Back",systemImage:"chevron.left") { tab.leaveBranchActions() }
            .labelStyle(.iconOnly).help("Back to quick actions")
        BranchPicker(tab:tab,ref:tab.selectedRef,placeholder:"Source",choice:$tab.source)
        Image(systemName:"arrow.right").foregroundStyle(.secondary)
        BranchPicker(tab:tab,ref:tab.targetRef,placeholder:"Destination",choice:$tab.destination)
        Spacer(minLength:0)
        more.labelStyle(.iconOnly)
        if tab.branchAction == .compare && tab.comparison == nil {
            Button("Compare") { tab.compare() }.disabled(!tab.canCompare).buttonStyle(.borderedProminent)
        } else {
            Button("Compare") { tab.compare() }.disabled(!tab.canCompare)
            Button("Merge & Push…") { tab.previewSelectedMerge() }
                .disabled(!tab.canPreviewMerge).buttonStyle(.borderedProminent)
                .help("Preview Merge & Push ⇧⌘M")
        }
    }

    private var more: some View {
        Menu {
            LocalMenu(tab:tab,includeCommitActions:false)
            Divider()
            Button("Resolve & Continue…") { tab.present(.resolution) }
        } label: { Label("More",systemImage:"ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize().help("Local history actions").disabled(tab.slow)
    }
}
