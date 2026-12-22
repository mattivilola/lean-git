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
    work.active?.closePatch()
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
