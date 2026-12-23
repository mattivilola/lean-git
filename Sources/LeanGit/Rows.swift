import AppKit
import GitCore
import SwiftUI

struct Rows: NSViewRepresentable {
    let tab: Session
    let tracking: Tracking?
    let snapshot: Snapshot
    let query: String
    let matches: [Int]?
    let selected: String?
    let file: Change?
    let lines: Patch

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let view = NSScrollView()
        let table = NavigationTable()
        table.actions = { [weak coordinator = context.coordinator] row in
            guard let coordinator, coordinator.model.file == nil, coordinator.indexes.indices.contains(row) else { return nil }
            let model = coordinator.model
            return model.tab.commitMenu(model.snapshot.commits[coordinator.indexes[row]])
        }
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("content"))
        column.resizingMask = .autoresizingMask
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(column)
        view.documentView = table
        view.hasVerticalScroller = true
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.draggable = { [weak coordinator = context.coordinator] in coordinator?.branch($0).map(NavigationTable.Drag.branch) }
        table.applyDrop = { [weak coordinator = context.coordinator] in coordinator?.model.tab.dropped($0,onto:$1) }
        context.coordinator.table = table
        view.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.didScroll),
            name: NSView.boundsDidChangeNotification, object: view.contentView)
        return view
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(self, view: view)
    }
    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        var model: Rows
        weak var table: NSTableView?
        var indexes = [Int]()
        var updating = false
        var initialized = false
        let dates: DateFormatter = {
            let f = DateFormatter()
            f.setLocalizedDateFormatFromTemplate("MMMd HHmm")
            return f
        }()
        init(_ value: Rows) { model = value }
        @objc func didScroll() {
            guard !updating, let table else { return }
            if model.file != nil {
                if model.tab.file?.id == model.file?.id { model.tab.patchOrigin = table.visibleRect.origin }
            } else {
                let top = table.rows(in: table.visibleRect).location
                if indexes.indices.contains(top) { model.tab.reviewAnchor = model.snapshot.commits[indexes[top]].id }
            }
        }
        func update(_ next: Rows, view: NSScrollView) {
            guard let table else { return }
            updating = true
            defer { updating = false }
            let old = model
            let changedTab = old.tab !== next.tab
            let changedFile = old.file?.id != next.file?.id
            let changed = !initialized || changedTab || changedFile || old.query != next.query ||
                old.lines.count != next.lines.count ||
                old.snapshot.generation != next.snapshot.generation
            model = next
            if changed {
                let top = table.rows(in: table.visibleRect).location
                let anchor = !changedTab && indexes.indices.contains(top) ? old.snapshot.commits[indexes[top]].id : nil
                let diff = next.file != nil
                table.rowHeight = diff ? 21 : 29
                view.hasHorizontalScroller = diff
                table.columnAutoresizingStyle = diff ? .noColumnAutoresizing : .lastColumnOnlyAutoresizingStyle
                let length = diff ? next.lines.maxLineBytes : 0
                table.tableColumns.first?.width = diff ? max(1200,view.bounds.width,CGFloat(length)*9+114) : view.bounds.width
                indexes = diff ? [] : next.matches ?? Array(next.snapshot.commits.indices)
                table.reloadData()
                if !diff {
                    let preserve = changedTab || (old.query == next.query && !changedFile)
                    let id = preserve ? anchor ?? next.tab.reviewAnchor : nil
                    if let id, let row = indexes.firstIndex(where: { next.snapshot.commits[$0].id == id }) {
                        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY))
                    } else if changedTab || changedFile { table.scroll(.zero) }
                } else if changedTab || changedFile || !initialized { table.scroll(next.tab.patchOrigin) }
                initialized = true
            } else if old.tracking != next.tracking && next.file == nil {
                let rows = table.rows(in:table.visibleRect)
                if rows.length > 0 { table.reloadData(forRowIndexes:IndexSet(integersIn:rows.location..<NSMaxRange(rows)),columnIndexes:[0]) }
            }
            if next.file == nil {
                if let row = indexes.firstIndex(where: { next.snapshot.commits[$0].id == next.selected }) {
                    if table.selectedRow != row { table.selectRowIndexes([row], byExtendingSelection: false) }
                    if !changedTab && (next.selected != old.selected || changedFile) { table.scrollRowToVisible(row) }
                } else { table.deselectAll(nil) }
            }
        }
        func branch(_ row:Int) -> Reference? {
            guard model.file == nil, indexes.indices.contains(row) else { return nil }
            let id = model.snapshot.commits[indexes[row]].id
            let local = (model.snapshot.labels[id] ?? []).filter(\.local)
            // Coincident branch tips are ambiguous. Drag those by name from the sidebar.
            return local.count == 1 ? local[0] : nil
        }
        func numberOfRows(in tableView: NSTableView) -> Int { model.file == nil ? indexes.count : model.lines.count }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, model.file == nil, let row = table?.selectedRow, indexes.indices.contains(row) else { return }
            let commit = model.snapshot.commits[indexes[row]]
            if model.selected != commit.id { model.tab.select(commit) }
        }
        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            let key = NSUserInterfaceItemIdentifier("row")
            let cell = tableView.makeView(withIdentifier: key, owner: self) as? RowView ?? RowView()
            cell.identifier = key
            if model.file != nil {
                guard model.lines.lines.indices.contains(row) else { return nil }
                cell.toolTip = nil
                let number = model.lines.numbers[row]
                cell.content = .line(old:number.old,new:number.new,model.lines.lines[row])
                cell.setAccessibilityLabel(model.lines.lines[row])
            } else {
                guard indexes.indices.contains(row), model.snapshot.commits.indices.contains(indexes[row]) else { return nil }
                let i = indexes[row]
                let commit = model.snapshot.commits[i]
                let refs = model.snapshot.labels[commit.id] ?? []
                let head = model.snapshot.current.oid == commit.id
                let label = model.snapshot.tipLabel(commit.id,tracking:model.tracking)
                cell.content = .commit(commit,model.snapshot.lanes[i],label,head,dates.string(from:commit.date),model.query.isEmpty)
                cell.toolTip = ([commit.subject,commit.author] + refs.map(\.name)).joined(separator:"\n")
                cell.setAccessibilityLabel("\(label?.description ?? "") \(commit.subject), \(commit.author), \(commit.parents.count) parents")
            }
            cell.setAccessibilityElement(true)
            cell.setAccessibilityRole(.staticText)
            return cell
        }
    }
}

final class RowView: NSTableCellView {
    enum Content {
        case commit(Commit,Lane,TipLabel?,Bool,String,Bool)
        case line(old:Int?,new:Int?,String)
    }
    var content: Content? { didSet { needsLayout = true; needsDisplay = true } }
    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { needsLayout = true; needsDisplay = true } }
    // A small fixed vocabulary. Reuse the configured vector symbols across
    // scrolling, focus changes and tabs. The palette uses dynamic system colors.
    private static var icons = [String:NSImage]()
    private static func icon(_ name:String, tint:NSColor, selected:Bool, head:Bool) -> NSImage? {
        let key = (selected ? "selected." : head ? "head." : "ref.") + name
        if let image = icons[key] { return image }
        let config = NSImage.SymbolConfiguration(pointSize:11,weight:.medium)
            .applying(.init(paletteColors:[tint]))
        let image = NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(config)
        icons[key] = image
        return image
    }
    private static let colors: [NSColor] = [LeanBrand.cobalt,.systemTeal,.systemPurple,.systemOrange,.systemPink,.systemGreen]
    private lazy var labels: [NSTextField] = (0..<3).map { _ in
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.isSelectable = false
        label.setAccessibilityElement(false)
        addSubview(label)
        return label
    }
    private var refs: CGFloat { bounds.width < 550 ? 123 : 166 }
    private var graphWidth: CGFloat { min(126,max(46,bounds.width*0.105)) }
    override func layout() {
        super.layout()
        let selected = backgroundStyle == .emphasized
        let ink = selected ? NSColor.white : .labelColor
        let quiet = selected ? NSColor.white.withAlphaComponent(0.86) : .secondaryLabelColor
        var used = 0
        func text(_ s: String, _ x: CGFloat, _ w: CGFloat, _ color: NSColor, _ font: NSFont, _ alignment: NSTextAlignment = .left, truncation:NSLineBreakMode = .byTruncatingTail) {
            guard w > 0 else { return }
            let label = labels[used]
            used += 1
            label.isHidden = false
            if label.lineBreakMode != truncation { label.lineBreakMode = truncation }
            if label.stringValue != s { label.stringValue = s }
            if label.font != font { label.font = font }
            if label.textColor != color { label.textColor = color }
            if label.alignment != alignment { label.alignment = alignment }
            // All fields are single line. Avoid measuring a potentially long
            // subject or patch string to find the height of its font.
            let h = ceil(font.ascender - font.descender + font.leading) + 2
            label.frame = NSRect(x:x,y:floor(bounds.midY-h/2),width:w,height:h)
        }
        switch content {
        case let .line(old,new,line):
            let digits = NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular)
            text(old.map(String.init) ?? "",4,44,quiet,digits,.right)
            text(new.map(String.init) ?? "",50,44,quiet,digits,.right)
            text(line,104,bounds.width-110,ink,.monospacedSystemFont(ofSize:12,weight:.regular))
        case let .commit(c,_,label,head,date,showGraph):
            if let label {
                let start = 14 + CGFloat(label.symbols.count) * 16
                let extra = label.extra > 0 ? " · +\(label.extra)" : ""
                let suffix = label.distance.isEmpty ? extra : "  "+label.distance
                text(label.name+suffix,start,refs-start-9,ink,.systemFont(ofSize:11,weight:.medium),truncation:.byTruncatingMiddle)
            }
            let trailing: CGFloat = bounds.width > 590 ? 112 : 0
            let start = refs+(showGraph ? graphWidth : 8)+2
            text(c.subject,start,bounds.width-start-trailing-8,ink,.systemFont(ofSize:13,weight:head ? .semibold : .regular))
            if trailing > 0 { text(date,bounds.width-trailing,108,quiet,.systemFont(ofSize:11)) }
        case nil: break
        }
        for label in labels.dropFirst(used) { label.isHidden = true }
    }
    override func draw(_ dirtyRect: NSRect) {
        let selected = backgroundStyle == .emphasized
        let center = bounds.midY
        switch content {
        case let .line(_,_,line):
            let mark: NSColor? = line.hasPrefix("+") ? .systemGreen : line.hasPrefix("-") ? .systemRed : line.hasPrefix("@@") ? .systemBlue : nil
            if !selected, let mark { mark.withAlphaComponent(0.11).setFill(); bounds.fill() }
        case let .commit(c,lane,label,head,_,showGraph):
            let graph = graphWidth
            if let label {
                let tint: NSColor = selected ? .white : head ? LeanBrand.cobalt : .systemTeal
                tint.withAlphaComponent(0.15).setFill()
                NSBezierPath(roundedRect:NSRect(x:8,y:4,width:refs-13,height:21),xRadius:6,yRadius:6).fill()
                for (i,symbol) in label.symbols.enumerated() {
                    guard let icon = Self.icon(symbol,tint:tint,selected:selected,head:head) else { continue }
                    let scale = min(14/icon.size.width,14/icon.size.height)
                    let w = icon.size.width*scale, h = icon.size.height*scale
                    icon.draw(in:NSRect(x:20+CGFloat(i)*16-w/2,y:center-h/2,width:w,height:h),from:.zero,
                              operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
                }
            }
            if showGraph {
                NSGraphicsContext.saveGraphicsState()
                NSRect(x:refs,y:0,width:graph,height:bounds.height).clip()
                func point(_ column:Int,_ y:CGFloat) -> NSPoint {
                    NSPoint(x:refs+10+CGFloat(column)*13,y:y)
                }
                func edge(_ a: NSPoint,_ b:NSPoint,_ color:Int) {
                    let path = NSBezierPath()
                    path.lineWidth = 1.8
                    path.move(to:a)
                    let mid = (a.y+b.y)*0.5
                    path.curve(to:b,controlPoint1:NSPoint(x:a.x,y:mid),controlPoint2:NSPoint(x:b.x,y:mid))
                    (selected ? .white : Self.colors[color % Self.colors.count]).setStroke()
                    path.stroke()
                }
                let node = point(lane.column,center)
                if lane.incoming { edge(point(lane.column,0),node,lane.color) }
                for e in lane.through { edge(point(e.from,0),point(e.to,bounds.height),e.color) }
                for e in lane.outgoing { edge(node,point(e.to,bounds.height),e.color) }
                let r: CGFloat = head ? 5.5 : 4
                let dot = NSBezierPath(ovalIn:NSRect(x:node.x-r,y:center-r,width:2*r,height:2*r))
                (selected ? .white : Self.colors[lane.color % Self.colors.count]).setFill()
                dot.fill()
                if c.parents.count > 1 {
                    NSColor.controlBackgroundColor.setFill()
                    NSBezierPath(ovalIn:NSRect(x:node.x-2,y:center-2,width:4,height:4)).fill()
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        case nil: break
        }
    }
}
