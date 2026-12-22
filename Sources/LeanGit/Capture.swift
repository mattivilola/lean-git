import AppKit
import ScreenCaptureKit

/// Local fixture-only smoke test. Never request capture of other applications.
@MainActor func captureIfRequested(_ work: Workspace) async {
    guard work.demo != nil, let directory = ProcessInfo.processInfo.environment["LEANGIT_CAPTURE"],
          let session = work.active else { return }
    let folder = URL(filePath:directory)
    defer { NSApplication.shared.terminate(nil) }
    for _ in 0..<150 {
        if session.snapshot != nil && !session.reading { break }
        try? await Task.sleep(for:.milliseconds(100))
    }
    guard let window = NSApplication.shared.windows.first(where: { $0.contentView != nil && $0.isVisible }) else { return }
    let launch = Double(DispatchTime.now().uptimeNanoseconds-work.started)/1e6
    window.setContentSize(NSSize(width:1360,height:800))
    window.center()
    for (name,appearance) in [("history",NSAppearance.Name.aqua),("review",.darkAqua),("diff",.aqua)] {
        work.captureScheme = appearance == .darkAqua ? .dark : .light
        NSApp.appearance = NSAppearance(named:appearance)
        window.appearance = NSAppearance(named:appearance)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        if name == "review" { session.compare() }
        if name == "diff", let file = session.changes.first(where: { $0.path.hasSuffix("/Selection.swift") }) { session.show(file) }
        for _ in 0..<80 {
            try? await Task.sleep(for:.milliseconds(100))
            if !session.reading && (session.file == nil || !session.patch.isEmpty) { break }
        }
        // Wait for a real resource sample instead of photographing the startup placeholder.
        try? await Task.sleep(for:name == "history" ? .seconds(13) : .milliseconds(450))
        do {
            let content = try await SCShareableContent.currentProcess
            guard let own = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { continue }
            let filter = SCContentFilter(desktopIndependentWindow: own)
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width)*2
            config.height = Int(window.frame.height)*2
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
            try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent(name+".png"))
        } catch {
            try? Data(error.localizedDescription.utf8).write(to:folder.appendingPathComponent("failure.txt"))
        }
    }

    if let demo = ProcessInfo.processInfo.environment["LEANGIT_PANEL_DEMO"] {
        let panel:String
        switch demo {
        case "blame":
            guard let file = session.file else { return }
            panel = "blame"
            session.inspect(file)
        case "rebase":
            guard let master = session.branches.first(where:{ $0.name == "refs/heads/master" }) else { return }
            panel = "rebase"
            session.previewHistory(.rebase,target:master)
        case "inbox":
            panel = "inbox"
            session.closePatch()
            session.openInbox()
        case "resolution":
            panel = "resolution"
            session.sheet = .resolution
        default:
            panel = "changes"
            session.closePatch()
            session.openChanges()
            let working = session.working
            for _ in 0..<80 {
                try? await Task.sleep(for:.milliseconds(100))
                if working.copy != nil && !working.reloading && (working.selection.isEmpty || working.shown != nil) { break }
            }
        }
        try? await Task.sleep(for:.seconds(2))
        // Changes is part of the window; the other panels are sheets over it.
        if panel == "changes" || window.attachedSheet != nil {
            do {
                let content = try await SCShareableContent.currentProcess
                if let own = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
                    let config = SCStreamConfiguration()
                    config.width = Int(window.frame.width)*2
                    config.height = Int(window.frame.height)*2
                    config.showsCursor = false
                    config.ignoreShadowsSingleWindow = true
                    let image = try await SCScreenshotManager.captureImage(
                        contentFilter:SCContentFilter(desktopIndependentWindow:own),configuration:config)
                    try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent(panel+".png"))
                }
            } catch { try? Data("Panel capture failed".utf8).write(to:folder.appendingPathComponent("failure.txt")) }
        }
        session.sheet = nil
        return
    }
    let metrics = await measure(work, window:window, launch:launch)
    try? Data(metrics.utf8).write(to:folder.appendingPathComponent("measurements.txt"))
}

@MainActor private func measure(_ work:Workspace,window:NSWindow,launch:Double) async -> String {
    func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds)/1e6 }
    func footprint() -> Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) { proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0) }
        }
        return result == 0 ? Double(info.ri_phys_footprint)/1e6 : -1
    }
    func historyTable(_ view:NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView, table.delegate is Rows.Coordinator { return table }
        for child in view.subviews { if let table = historyTable(child) { return table } }
        return nil
    }
    func timings(_ values:[Double]) -> String {
        let v = values.sorted()
        return v.isEmpty ? "unavailable" : String(format:"n=%d median %.2f p95 %.2f max %.2f ms",v.count,v[v.count/2],v[Int(ceil(Double(v.count)*0.95))-1],v.last!)
    }
    var results = [String(format:"Workspace init to first files (100ms sampling): %.1f ms",launch)]
    work.active?.endComparison()
    try? await Task.sleep(for:.milliseconds(200))
    results.append(String(format:"Single loaded repo after captures: %.1f MB",footprint()))
    var scroll = [Double]()
    if let table = historyTable(window.contentView) {
        for row in stride(from:25,to:min(250,table.numberOfRows),by:3) {
            let start = now()
            table.scrollRowToVisible(row)
            table.displayIfNeeded()
            scroll.append(now()-start)
            try? await Task.sleep(for:.milliseconds(17))
        }
    }
    results.append("Table scroll and display calls: "+timings(scroll))
    for tab in work.tabs {
        work.focus(tab)
        for _ in 0..<300 {
            if tab.snapshot != nil && !tab.reading && !tab.loading { break }
            try? await Task.sleep(for:.milliseconds(10))
        }
    }
    var times = [Double]()
    for i in 0..<30 {
        let tab = work.tabs[i % work.tabs.count]
        let t = now()
        work.focus(tab)
        for _ in 0..<200 {
            try? await Task.sleep(for:.milliseconds(2))
            if let table = historyTable(window.contentView),
               let coordinator = table.delegate as? Rows.Coordinator, coordinator.model.tab === tab,table.numberOfRows > 0 {
                window.displayIfNeeded()
                times.append(now()-t)
                break
            }
        }
        try? await Task.sleep(for:.milliseconds(90))
    }
    results.append("Warm switches to correct populated table: "+timings(times))
    try? await Task.sleep(for:.seconds(2))
    results.append(String(format:"Seven tabs after switches: %.1f MB",footprint()))
    window.makeFirstResponder(nil)
    let start = now()
    let cpu = clock()
    try? await Task.sleep(for:.seconds(30))
    let pct = Double(clock()-cpu)/Double(CLOCKS_PER_SEC)*100000/(now()-start)
    results.append(String(format:"30 second foreground quiet sample (app only): %.3f%%",pct))
    return results.joined(separator:"\n")
}

/// Opt-in local profiling. Record aggregate timing and footprint only.
@MainActor func profileCheckout(_ work: Workspace) async {
    let env = ProcessInfo.processInfo.environment
    guard work.demo != nil, let session = work.active, let output = env["LEANGIT_PROFILE"],
          let begin = Double(env["LEANGIT_BEGIN"] ?? "") else { return }
    defer { NSApplication.shared.terminate(nil) }
    func elapsed() -> Int { Int((Date().timeIntervalSince1970-begin)*1000) }
    func table(_ view:NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let t = view as? NSTableView, let rows = t.delegate as? Rows.Coordinator,
           rows.model.tab === session, t.numberOfRows > 0 { return t }
        for child in view.subviews { if let t = table(child) { return t } }
        return nil
    }
    func mb() -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) { proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0) }
        }
        return status == 0 ? Double(info.ri_phys_footprint)/1e6 : -1
    }
    var timing = ["view_task_ms":Double(elapsed())]
    for _ in 0..<1500 {
        if let snap = session.snapshot, let t = NSApp.windows.compactMap({table($0.contentView)}).first {
            t.window?.displayIfNeeded()
            timing["table_ms"] = timing["table_ms"] ?? Double(elapsed())
            if session.selection != nil && !session.reading && session.error == nil {
                timing["files_ms"] = Double(elapsed())
                timing["refs"] = Double(snap.refs.count)
                timing["rows"] = Double(t.numberOfRows)
                timing["initial_refreshes"] = Double(session.refreshes)
                break
            }
        }
        try? await Task.sleep(for:.milliseconds(10))
    }
    guard timing["files_ms"] != nil else { return }
    if let read = session.firstRead {
        timing["read_start_ms"] = (read.start.timeIntervalSince1970-begin)*1000
        timing["graph_ready_ms"] = (read.ready.timeIntervalSince1970-begin)*1000
        timing["graph_delivery_ms"] = (read.delivered.timeIntervalSince1970-begin)*1000
    }
    try? await Task.sleep(for:.seconds(2))
    timing["MB"] = mb()
    if let seconds = Int(env["LEANGIT_IDLE"] ?? ""), seconds > 0 {
        for phase in ["active","hidden"] {
            if phase == "hidden" { NSApp.hide(nil) }
            try? await Task.sleep(for:.seconds(2))
            let start = elapsed(), cpu = clock(), refreshes = session.refreshes
            try? await Task.sleep(for:.seconds(phase == "hidden" ? seconds : min(seconds,30)))
            timing[phase+"_cpu"] = Double(clock()-cpu)/Double(CLOCKS_PER_SEC)*100000/Double(elapsed()-start)
            timing[phase+"_MB"] = mb()
            timing[phase+"_refreshes"] = Double(session.refreshes-refreshes)
        }
    }
    try? JSONSerialization.data(withJSONObject:timing,options:.sortedKeys).write(to:URL(filePath:output),options:.withoutOverwriting)
}
