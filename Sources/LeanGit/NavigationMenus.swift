import AppKit
import GitCore

/// Keep local gestures inside the workspace. A table drag must not first
/// select the source, dismiss an open review or accept text from another app.
final class NavigationTable: NSTableView {
    enum Drag: Equatable { case branch(Reference), section(SidebarSection) }
    var actions: ((Int) -> NSMenu?)?
    var draggable: ((Int) -> Drag?)?
    var applyDrop: ((Drag, Drag) -> Void)?
    var activate: ((Int) -> Void)?
    private var press: (source:Drag, point:NSPoint, row:Int)?
    private var dragging = false
    private weak var dropHighlight: NSTableRowView?
    private func index(_ event:NSEvent) -> Int { row(at:convert(event.locationInWindow,from:nil)) }
    override func menu(for event: NSEvent) -> NSMenu? {
        let i = index(event)
        return i >= 0 ? actions?(i) : nil
    }
    override func mouseDown(with event:NSEvent) {
        clearDrag()
        let i = index(event)
        let hit = hitTest(superview?.convert(event.locationInWindow,from:nil) ?? .zero)
        guard event.clickCount == 1, !event.modifierFlags.contains(.control), !(hit is NSButton),
              i >= 0, let source = draggable?(i) else { super.mouseDown(with:event); return }
        window?.makeFirstResponder(self)
        press = (source,event.locationInWindow,i)
    }
    private func destination(_ event:NSEvent, source:Drag) -> (NavigationTable,Int,Drag)? {
        guard let content = window?.contentView else { return nil }
        var view = content.hitTest(content.superview?.convert(event.locationInWindow,from:nil) ?? event.locationInWindow)
        while let child = view, !(child is NavigationTable) { view = child.superview }
        guard let table = view as? NavigationTable else { return nil }
        let i = table.index(event)
        guard i >= 0, let target = table.draggable?(i), source != target else { return nil }
        switch (source,target) {
        case (.branch,.branch), (.section,.section): return (table,i,target)
        default: return nil
        }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let press else { super.mouseDragged(with:event); return }
        let p = event.locationInWindow
        guard dragging || hypot(p.x-press.point.x,p.y-press.point.y) >= 4 else { return }
        dragging = true
        // Keep distant headings and branches reachable when a section is long.
        if p.x >= convert(visibleRect,to:nil).minX && p.x <= convert(visibleRect,to:nil).maxX {
            _ = autoscroll(with:event)
        }
        dropHighlight?.backgroundColor = .clear
        guard let (table,i,_) = destination(event,source:press.source) else { return }
        dropHighlight = table.rowView(atRow:i,makeIfNecessary:false)
        dropHighlight?.backgroundColor = LeanBrand.cobalt.withAlphaComponent(0.18)
    }
    override func mouseUp(with event:NSEvent) {
        guard let press else { super.mouseUp(with:event); return }
        defer { clearDrag() }
        guard draggable?(press.row) == press.source else { return }
        if dragging {
            if let (table,_,target) = destination(event,source:press.source) {
                table.applyDrop?(press.source,target)
            }
        } else if index(event) == press.row {
            selectRowIndexes([press.row],byExtendingSelection:false)
            activate?(press.row)
        }
    }
    private func clearDrag() {
        dropHighlight?.backgroundColor = .clear
        dropHighlight = nil
        press = nil
        dragging = false
    }
    override func cancelOperation(_ sender: Any?) {
        if press != nil { clearDrag() } else { super.cancelOperation(sender) }
    }
}

private final class MenuAction: NSMenuItem {
    private let run: () -> Void
    init(_ title:String, _ run:@escaping () -> Void) {
        self.run = run
        super.init(title:title,action:#selector(invoke),keyEquivalent:"")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { run() }
}

extension NSMenu {
    func option(_ title:String, enabled:Bool = true, _ run:@escaping () -> Void) {
        autoenablesItems = false
        let item = MenuAction(title, run)
        item.isEnabled = enabled
        addItem(item)
    }
}

@MainActor func copyText(_ value:String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType:.string)
}

extension Session {
    func commitMenu(_ commit:Commit) -> NSMenu {
        let menu = NSMenu()
        menu.option("Show changes") { self.select(commit) }
        menu.option("Copy commit hash") { copyText(commit.id) }
        menu.option("Copy commit title") { copyText(commit.subject) }
        if let branch = currentBranch, commit.parents.count <= 1 {
            menu.addItem(.separator())
            for kind in [LocalAction.pick, .revert] {
                menu.option(kind.rawValue+" "+commit.id.prefix(8)+" on "+branch.short+"…", enabled:busy == nil) {
                    guard self.currentBranch == branch else { return }
                    self.previewHistory(kind,commit:commit.id)
                }
            }
        }
        for ref in snapshot?.labels[commit.id] ?? [] where ref.local || ref.remote {
            let item = NSMenuItem()
            item.title = ref.short
            item.submenu = branchMenu(ref)
            menu.addItem(item)
        }
        return menu
    }

    func switchBranch(_ ref:Reference, work:Workspace) {
        if let tree = snapshot?.trees.first(where:{ $0.branch == ref.name }) {
            work.open(tree.path)
        } else { requestSwitch(ref) }
    }

    func branchMenu(_ ref:Reference, work:Workspace? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.option("Show tip in history") { self.reveal(ref) }
        menu.option("Copy "+(ref.tag ? "tag" : "branch")+" name") { copyText(ref.short) }
        if ref.tag { return menu }
        if let target = reviewTarget(ref), ref != currentBranch {
            menu.option("Review against "+target.short) { self.review(ref) }
        }
        if ref.local && ref != currentBranch, let work {
            let linked = snapshot?.trees.contains(where:{ $0.branch == ref.name }) == true
            menu.option((linked ? "Open worktree for " : "Switch to ")+ref.short+"…",enabled:busy == nil) {
                self.switchBranch(ref, work:work)
            }
        }
        if let owner = currentBranch, ref != owner {
            menu.addItem(.separator())
            menu.option("Merge "+ref.short+" into "+owner.short+" locally…",enabled:busy == nil) {
                guard self.currentBranch == owner else { return }
                self.previewHistory(.merge,target:ref)
            }
            menu.option("Rebase "+owner.short+" onto "+ref.short+"…",enabled:busy == nil) {
                guard self.currentBranch == owner else { return }
                self.previewHistory(.rebase,target:ref)
            }
        }
        if ref.local {
            if let to = (ref == currentBranch ? targetRef : currentBranch), to.local, to != ref {
                menu.option("Merge & Push "+ref.short+" into "+to.short+"…",enabled:busy == nil) {
                    self.mergePreview(ref,to)
                }
            }
            if ref == currentBranch {
                menu.option("Review pull or push…",enabled:busy == nil) { self.reviewSync() }
            }
        }
        return menu
    }

    func dropped(_ source:NavigationTable.Drag, onto destination:NavigationTable.Drag) {
        switch (source,destination) {
        case let (.section(from),.section(to)): sidebar.move(from,onto:to)
        case let (.branch(from),.branch(to)):
            guard from.local, to.local, from.name != to.name,
                  snapshot?.branch(named:from.name) == from, snapshot?.branch(named:to.name) == to else { return }
            present(.branchActions(from,to))
        default: break
        }
    }
}
