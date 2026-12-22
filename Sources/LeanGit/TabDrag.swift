import SwiftUI
import GitCore

extension Workspace {
    func moveTab(_ id:UUID, relativeTo target:UUID, after:Bool) {
        RepositoryOrder.move(&tabs,id:id,relativeTo:target,after:after)
        remember()
    }

    func nudge(_ tab:Session, by offset:Int) {
        guard let i = tabs.firstIndex(where:{ $0 === tab }), tabs.indices.contains(i+offset) else { return }
        moveTab(tab.id,relativeTo:tabs[i+offset].id,after:offset > 0)
    }
}

private struct TabFrames: PreferenceKey {
    static let defaultValue: [UUID:CGRect] = [:]
    static func reduce(value:inout [UUID:CGRect], nextValue:()->[UUID:CGRect]) {
        value.merge(nextValue()) { _,last in last }
    }
}

struct RepositoryTabs: View {
    let work:Workspace
    @State private var frames = [UUID:CGRect]()
    @GestureState private var drag: Drag?
    private struct Drag {
        let source, target:UUID
        let after:Bool
    }

    private func position(_ id:UUID, at point:CGPoint) -> Drag? {
        guard let nearest = frames.min(by: { abs($0.value.midX-point.x) < abs($1.value.midX-point.x) }),
              point.y >= -20 && point.y <= nearest.value.maxY+20 else { return nil }
        return Drag(source:id,target:nearest.key,after:point.x >= nearest.value.midX)
    }

    private func dragging(_ tab:Session) -> some Gesture {
        DragGesture(minimumDistance:5,coordinateSpace:.named("repositoryTabs"))
            .updating($drag) { value,state,_ in state = position(tab.id,at:value.location) }
            .onEnded { value in
                guard let drop = position(tab.id,at:value.location) else { return }
                work.moveTab(drop.source,relativeTo:drop.target,after:drop.after)
            }
    }

    private func item(_ tab:Session) -> some View {
        let active = work.active === tab
        return HStack(spacing:9) {
            HStack {
                Image(systemName:"arrow.triangle.branch").foregroundStyle(active ? LeanBrand.accent : .secondary)
                Text(tab.repo.name).fontWeight(active ? .semibold : .regular)
                if work.tabs.filter({ $0.repo.name == tab.repo.name }).count > 1 {
                    Text(URL(filePath:tab.repo.path).deletingLastPathComponent().lastPathComponent).foregroundStyle(.secondary)
                }
                WorkBadge(badge:tab.working.badge)
            }.frame(height:30).contentShape(Rectangle())
                .gesture(dragging(tab))
                .onTapGesture { work.focus(tab) }
                .accessibilityElement(children:.combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { work.focus(tab) }
                .accessibilityAction(named:"Move Tab Left") { work.nudge(tab,by:-1) }
                .accessibilityAction(named:"Move Tab Right") { work.nudge(tab,by:1) }
            Button("Close",systemImage:"xmark") { work.close(tab) }
                .buttonStyle(.plain).labelStyle(.iconOnly).font(.caption2).foregroundStyle(.secondary)
        }.padding(.horizontal,11).frame(height:30)
            .background(active ? LeanBrand.accent.opacity(0.13) : Color.clear,in:.rect(cornerRadius:8))
            .opacity(drag?.source == tab.id ? 0.45 : 1)
            .overlay(alignment:drag?.after == true ? .trailing : .leading) {
                if drag?.target == tab.id {
                    Capsule().fill(LeanBrand.accent).frame(width:3,height:25).allowsHitTesting(false)
                }
            }
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key:TabFrames.self,value:[tab.id:geo.frame(in:.named("repositoryTabs"))])
                }
            }
            .contextMenu {
                Button("Move Tab Left") { work.nudge(tab,by:-1) }.disabled(work.tabs.first === tab)
                Button("Move Tab Right") { work.nudge(tab,by:1) }.disabled(work.tabs.last === tab)
            }
            .id(tab.id).help(tab.repo.path)
    }
    var body: some View {
        HStack(spacing:4) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing:4) { ForEach(work.tabs) { tab in item(tab) } }
                        .coordinateSpace(name:"repositoryTabs")
                        .onPreferenceChange(TabFrames.self) { frames = $0 }
                }.scrollIndicators(.hidden)
                    .onChange(of:work.active?.id,initial:true) { _,id in if let id { reader.scrollTo(id) } }
            }
            Button("Open repository",systemImage:"plus") { work.choose() }.labelStyle(.iconOnly).buttonStyle(.plain).padding(.horizontal,9)
        }.padding(.horizontal,9).frame(height:41).background(.background)
    }
}
