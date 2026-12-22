import AppKit
import SwiftUI
import GitCore

private struct ProcessSample {
    let time = ProcessInfo.processInfo.systemUptime
    let cpu = clock()
    let memory: Double?
    init() {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) { proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0) }
        }
        memory = status == 0 ? Double(info.ri_phys_footprint)/1e6 : nil
    }
    func usage(since last:Self) -> Double? {
        let elapsed = time - last.time
        guard elapsed > 0, cpu >= last.cpu else { return nil }
        return 100 * Double(cpu - last.cpu) / Double(CLOCKS_PER_SEC) / elapsed
    }
}

/// Keep tick-driven state confined to the footer. Never launch Git for a CPU sample.
private struct Meter: NSViewRepresentable {
    let visible: Bool

    @MainActor final class Coordinator {
        let memory = NSTextField(labelWithString: "— MB")
        let cpu = NSTextField(labelWithString: "— CPU")
        var sampling: Task<Void,Never>?
        func start() {
            guard sampling == nil else { return }
            var last = ProcessSample()
            update(memory, last.memory.map { String(format:"%.1f MB",$0) } ?? "— MB")
            update(cpu,"— CPU")
            sampling = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(5),tolerance:.seconds(1)) }
                    catch { return }
                    guard let self else { return }
                    guard !NSApp.isHidden else { continue }
                    let sample = ProcessSample()
                    update(memory, sample.memory.map { String(format:"%.1f MB",$0) } ?? "— MB")
                    update(cpu, sample.usage(since:last).map { String(format:"%.2f%% CPU",$0) } ?? "— CPU")
                    last = sample
                }
            }
        }
        func stop() { sampling?.cancel(); sampling = nil }
        func update(_ field:NSTextField,_ value:String) {
            if field.stringValue != value { field.stringValue = value }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context:Context) -> NSView {
        let host = NSView(frame:NSRect(x:0,y:0,width:209,height:18))
        func metric(_ field:NSTextField,_ symbol:String,_ x:CGFloat,_ width:CGFloat,_ title:String,_ help:String) {
            let icon = NSImageView(frame:NSRect(x:x,y:2,width:15,height:14))
            icon.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
            icon.contentTintColor = .secondaryLabelColor
            field.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
            field.textColor = .secondaryLabelColor
            field.setAccessibilityLabel(title)
            field.frame = NSRect(x:x+18,y:1,width:width,height:16)
            icon.toolTip = help
            field.toolTip = help
            host.addSubview(icon)
            host.addSubview(field)
        }
        metric(context.coordinator.memory,"memorychip",0,74,"App memory","Physical footprint in decimal MB. Excludes Git processes.")
        metric(context.coordinator.cpu,"cpu",101,90,"App CPU","Sampled around every five seconds. 100% is one core. Excludes Git processes.")
        return host
    }
    func updateNSView(_ view:NSView,context:Context) {
        if visible { context.coordinator.start() } else { context.coordinator.stop() }
    }
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator) { coordinator.stop() }
}

struct StatusBar: View {
    let tab: Session
    @State private var visible = true
    @State private var times: [Int]?
    @State private var measuredAt = Date()
    private struct Key: Equatable {
        let session: UUID
        let visible: Bool
        let head: String?
        let refs: [Reference]
    }
    private func checkVisibility() {
        // The demo harness captures our window even when another app covers it.
        let env = ProcessInfo.processInfo.environment
        if env["LEANGIT_FIXTURES"] != nil && env["LEANGIT_CAPTURE"] != nil {
            visible = true
            return
        }
        visible = !NSApp.isHidden && NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
    }
    var body: some View {
        let key = Key(session:tab.id,visible:visible,head:tab.snapshot?.current.oid,refs:tab.snapshot?.refs ?? [])
        HStack(spacing:16) {
            if let snapshot = tab.snapshot {
                Label(snapshot.current.label,systemImage:"arrow.triangle.branch")
                    .foregroundStyle(LeanBrand.accent).lineLimit(1).truncationMode(.middle)
                Divider().frame(height:12)
                let count = times.map { list in list.filter { $0 > Int(measuredAt.timeIntervalSince1970)-86400 }.count }
                Label(count.map { "\($0) " + ($0 == 1 ? "commit" : "commits") + " · 24h" } ?? "— commits · 24h",systemImage:"clock")
                    .help("Unique commits in the past 24 hours across HEAD, local and remote-tracking branches and tags. Uses local Git history and committer time, including merges.")
                Label("\(snapshot.localCount) local branches",systemImage:"point.3.connected.trianglepath.dotted")
                Label("\(snapshot.trees.count) "+(snapshot.trees.count == 1 ? "worktree" : "worktrees"),systemImage:"folder")
            }
            Spacer(minLength:12)
            Meter(visible:visible).frame(width:209,height:18)
        }
        .font(.system(size:11,weight:.medium)).monospacedDigit().foregroundStyle(.secondary)
        .padding(.horizontal,15).frame(height:27)
        .background(.bar)
        .onAppear { checkVisibility() }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didChangeOcclusionStateNotification)) { _ in checkVisibility() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in checkVisibility() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)) { _ in visible = false }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didUnhideNotification)) { _ in checkVisibility() }
        .task(id:key) {
            times = nil
            guard key.visible, let head = key.head else { return }
            do {
                let values: [Int]
                if let cache = tab.activity, cache.head == head, cache.refs == key.refs,
                   (0..<300).contains(Date().timeIntervalSince(cache.sampled)) {
                    values = cache.times
                } else {
                    // Let the history table render and skip tabs the user only passes through.
                    try await Task.sleep(for:.milliseconds(350))
                    let repo = tab.repo
                    let worker = Task.detached(priority:.utility) { try repo.recentCommits(head:head) }
                    values = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                    try Task.checkCancellation()
                    tab.activity = (head, key.refs, values, Date())
                }
                try Task.checkCancellation()
                times = values
                measuredAt = Date()
                // Expire old commits from memory, at most once per minute.
                while !Task.isCancelled, let oldest = values.last(where:{ $0 > Int(measuredAt.timeIntervalSince1970)-86400 }) {
                    let delay = max(60,Double(oldest+86401)-Date().timeIntervalSince1970)
                    try await Task.sleep(for:.seconds(min(delay,86401)),tolerance:.seconds(5))
                    measuredAt = Date()
                }
            } catch { if !Task.isCancelled { times = nil } }
        }
    }
}
