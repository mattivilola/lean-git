import AppKit
import GitCore
import SwiftUI

/// The table owns mouse tracking and recycles only the visible rows. Session owns
/// disclosure, ordering and branch actions, including when a tab is restored.
struct SidebarTable: NSViewRepresentable {
    let tab: Session
    let work: Workspace
    let snapshot: Snapshot
    let layout: SidebarLayout
    let expanded: Set<String>
    let matches: BranchMatches?
    let tracking: Tracking?
    let saved: Set<String>

    enum Item {
        case section(SidebarSection, Int, Bool)
        case tree(Checkout)
        case folder(BranchFolders.Row, Bool)
        case branch(Reference, String, Int)
    }

    func items() -> [Item] {
        var result = [Item]()
        for section in layout.order {
            let open = layout.open.contains(section) || (matches != nil && section != .worktrees)
            switch section {
            case .worktrees:
                result.append(.section(section,snapshot.trees.count,open))
                if open { result += snapshot.trees.map(Item.tree) }
            case .tags:
                let tags = matches?.tags ?? snapshot.tags
                result.append(.section(section,tags.count,open))
                if open { result += tags.map { .branch($0,$0.short,0) } }
            case .local, .remotes:
                let local = section == .local
                let filtered = local ? matches?.locals : matches?.remotes
                let total = local ? snapshot.localCount : snapshot.branches.count - snapshot.localCount
                result.append(.section(section,filtered?.filter { $0.ref != nil }.count ?? total,open))
                guard open else { continue }
                let folders = local ? snapshot.locals : snapshot.remotes
                for row in filtered ?? folders.rows(expanded:expanded,query:"") {
                    if let ref = row.ref { result.append(.branch(ref,row.title,row.depth)) }
                    else { result.append(.folder(row,filtered != nil || expanded.contains(row.id))) }
                }
            }
        }
        return result
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let view = NSScrollView(), table = NavigationTable()
        let coordinator = context.coordinator
        table.style = .plain
        table.headerView = nil
        table.intercellSpacing = .zero
        table.rowHeight = 30
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier:.init("sidebar"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.target = coordinator
        table.action = #selector(Coordinator.choose(_:))
        table.actions = { [weak coordinator] in coordinator?.menu($0) }
        table.draggable = { [weak coordinator] in
            switch coordinator?.item($0) {
            case let .section(section,_,_): return .section(section)
            case let .branch(ref,_,_) where ref.local: return .branch(ref)
            default: return nil
            }
        }
        table.applyDrop = { [weak coordinator] in coordinator?.model.tab.dropped($0,onto:$1) }
        table.activate = { [weak coordinator] in coordinator?.activate($0) }
        table.setAccessibilityLabel("Sidebar")
        view.drawsBackground = false
        view.hasVerticalScroller = true
        view.documentView = table
        table.delegate = coordinator
        table.dataSource = coordinator
        return view
    }

    func updateNSView(_ view:NSScrollView, context:Context) {
        guard let table = view.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        let old = coordinator.model
        coordinator.model = self
        let changed = old.tab !== tab || old.snapshot.generation != snapshot.generation ||
            old.matches?.query != matches?.query || old.matches?.generation != matches?.generation ||
            old.layout != layout || old.expanded != expanded
        if changed || coordinator.items.isEmpty {
            coordinator.items = items()
            table.reloadData()
            if old.tab !== tab || old.matches?.query != matches?.query { table.scroll(.zero) }
        } else if old.tracking != tracking || old.saved != saved {
            let rows = table.rows(in:table.visibleRect)
            if rows.length > 0 { table.reloadData(forRowIndexes:IndexSet(integersIn:rows.location..<NSMaxRange(rows)),columnIndexes:[0]) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        var model: SidebarTable
        var items = [Item]()
        init(_ value:SidebarTable) { model = value }
        func numberOfRows(in tableView:NSTableView) -> Int { items.count }
        func item(_ row:Int) -> Item? { items.indices.contains(row) ? items[row] : nil }

        @objc func choose(_ table:NSTableView) {
            activate(table.clickedRow >= 0 ? table.clickedRow : table.selectedRow)
        }
        func activate(_ row:Int) {
            let tab = model.tab
            switch item(row) {
            case let .section(section,_,open):
                guard model.matches == nil || section == .worktrees else { return }
                if open { tab.sidebar.open.remove(section) } else { tab.sidebar.open.insert(section) }
            case let .folder(folder,_):
                if model.matches == nil { tab.toggleFolder(folder.id) }
            case let .tree(tree): model.work.open(tree.path)
            case let .branch(ref,_,_): tab.reveal(ref)
            case nil: break
            }
        }

        func menu(_ row:Int) -> NSMenu? {
            let tab = model.tab
            switch item(row) {
            case let .branch(ref,_,_): return tab.branchMenu(ref,work:model.work)
            case let .section(section,_,_):
                let menu = NSMenu(), order = tab.sidebar.order
                guard let index = order.firstIndex(of:section) else { return nil }
                for delta in [-1,1] where order.indices.contains(index+delta) {
                    menu.option(delta < 0 ? "Move up" : "Move down") {
                        tab.sidebar.move(section,onto:order[index+delta])
                    }
                }
                return menu
            default: return nil
            }
        }

        func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int) -> NSView? {
            guard let item = item(row) else { return nil }
            let key = NSUserInterfaceItemIdentifier("sidebarItem")
            let cell = tableView.makeView(withIdentifier:key,owner:self) as? SidebarCell ?? SidebarCell()
            cell.identifier = key
            cell.configure(item,model)
            return cell
        }
    }
}

private final class SidebarCell: NSTableCellView {
    private static var icons = [String:NSImage]()
    private static func icon(_ name:String, header:Bool) -> NSImage? {
        if let image = icons[name] { return image }
        let image = NSImage(systemSymbolName:name,accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:header ? 10 : 12,weight:.medium))
        icons[name] = image
        return image
    }
    let glyph = NSImageView(), title = NSTextField(labelWithString:""), count = NSTextField(labelWithString:"")
    let eye = NSButton(), arrow = NSButton()
    var indent:CGFloat = 0
    var review:(() -> Void)?, change:(() -> Void)?
    @objc func reviewBranch() { review?() }
    @objc func switchBranch() { change?() }

    override init(frame:NSRect) {
        super.init(frame:frame)
        title.lineBreakMode = .byTruncatingMiddle
        title.maximumNumberOfLines = 1
        count.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        count.textColor = .secondaryLabelColor
        for child in [glyph,title,count,eye,arrow] { addSubview(child) }
        for button in [eye,arrow] {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.target = self
            button.contentTintColor = LeanBrand.cobalt
        }
        eye.image = NSImage(systemSymbolName:"eye",accessibilityDescription:"Review")
        eye.action = #selector(reviewBranch)
        arrow.image = NSImage(systemSymbolName:"arrow.right.circle",accessibilityDescription:"Switch")
        arrow.action = #selector(switchBranch)
    }
    required init?(coder:NSCoder) { fatalError() }
    func configure(_ item:SidebarTable.Item, _ model:SidebarTable) {
        let tab = model.tab
        var symbol:String, current = false, header = false, detail = ""
        review = nil
        change = nil
        indent = 22
        toolTip = nil
        switch item {
        case let .section(section,n,open):
            header = true
            indent = 7
            symbol = open ? "chevron.down" : "chevron.right"
            detail = String(n)
            title.stringValue = section.rawValue
            toolTip = "Click to "+(open ? "collapse" : "expand")+" · Drag onto another heading to reorder"
        case let .tree(tree):
            symbol = tree == model.snapshot.current ? "folder.fill" : "folder"
            title.stringValue = tree.label
            toolTip = tree.path
        case let .folder(folder,open):
            symbol = open ? "folder.fill" : "folder"
            title.stringValue = folder.title
            detail = String(folder.count)
            indent += CGFloat(min(4,folder.depth))*10
        case let .branch(ref,label,depth):
            indent += CGFloat(min(4,depth))*10
            current = ref.name == model.snapshot.current.branch
            title.stringValue = label
            symbol = current ? "checkmark.circle.fill" : ref.tag ? "tag" : ref.remote ? "cloud" : "laptopcomputer"
            toolTip = ref.name + (ref.local ? " · Drag onto another local branch for actions" : "")
            if current { detail = model.tracking?.arrows ?? "" }
            if model.saved.contains(ref.name) { detail += " •"; toolTip = ref.name+" · Saved work" }
            if !current, let target = tab.reviewTarget(ref) {
                eye.toolTip = "Review "+ref.short+" against "+target.short
                review = { [weak tab] in tab?.review(ref) }
            }
            if ref.local && !current {
                arrow.toolTip = "Switch to "+ref.short
                change = { [weak tab, weak work = model.work] in
                    if let work { tab?.switchBranch(ref, work:work) }
                }
            }
        }
        eye.isHidden = review == nil
        arrow.isHidden = change == nil
        glyph.image = Self.icon(symbol,header:header)
        glyph.contentTintColor = current ? LeanBrand.cobalt : .secondaryLabelColor
        title.font = .systemFont(ofSize:header ? 12 : 13,weight:header || current ? .semibold : .regular)
        title.textColor = current ? LeanBrand.cobalt : .labelColor
        count.stringValue = detail
        setAccessibilityLabel([title.stringValue,detail,toolTip ?? ""].joined(separator:" "))
        needsLayout = true
    }
    private var detailWidth:CGFloat { count.stringValue.isEmpty ? 0 : min(80,ceil(count.intrinsicContentSize.width)+5) }
    override func layout() {
        super.layout()
        var right = bounds.width-9
        for button in [arrow,eye] where !button.isHidden {
            right -= 25
            button.frame = NSRect(x:right,y:3,width:24,height:24)
        }
        let w = detailWidth
        count.frame = NSRect(x:right-w,y:6,width:w,height:18)
        glyph.frame = NSRect(x:indent,y:6,width:17,height:18)
        title.frame = NSRect(x:indent+22,y:6,width:max(1,right-w-indent-25),height:18)
    }
}
