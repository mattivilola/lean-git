import AppKit
import CoreServices
import GitCore
import SwiftUI

private final class Watch {
    var stream: FSEventStreamRef?
    let changed: @Sendable () -> Void
    let roots:[String]
    private func receive(_ count:Int,_ paths:UnsafeMutableRawPointer,_ flags:UnsafePointer<FSEventStreamEventFlags>) {
        let names = paths.assumingMemoryBound(to:UnsafePointer<CChar>.self)
        for i in 0..<count {
            let event = String(cString:names[i])
            if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 ||
               !roots.contains(where:{ event.hasPrefix($0+"/objects/") || event.hasPrefix($0+"/logs/") }) {
                changed()
                return
            }
        }
    }
    init(_ paths: [String], changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        roots = paths
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, opaque, count, paths, flags, _ in
            if let opaque { Unmanaged<Watch>.fromOpaque(opaque).takeUnretainedValue().receive(count,paths,flags) }
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.12,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }
    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}

@MainActor
private func read<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
    let worker = Task.detached(priority: .userInitiated, operation: operation)
    return try await withTaskCancellationHandler {
        let value = try await worker.value
        try Task.checkCancellation()
        return value
    } onCancel: { worker.cancel() }
}

@MainActor @Observable final class Session: Identifiable {
    let id = UUID()
    let repo: Repository
    var snapshot: Snapshot?
    @ObservationIgnored var activity: (head: String, refs: [Reference], times: [Int], sampled: Date)?
    var sheet: OperationSheet?
    var busy: String?
    var notice: String?
    var saves: [BranchSave] = []
    var integration: Integration?
    var afterWrite = false
    var paused = false
    var selection: Commit?
    var source = ""
    var destination = ""
    var comparison: Comparison?
    var stale = false
    var changes: [Change] = []
    var file: Change?
    var patch: [String] = []
    var loading = false
    var reading = false
    var error: String?
    var filter = ""
    var expanded: Set<String> = []
    private var drafts = [String:String]()
    var draft:String {
        get { drafts[snapshot?.current.branch ?? ""] ?? "" }
        set { drafts[snapshot?.current.branch ?? ""] = newValue }
    }
    private var debounce: Task<Void,Never>?
    private var watched = [String]()
    func toggleFolder(_ key:String) {
        if !expanded.insert(key).inserted { expanded.remove(key) }
        if ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil {
            UserDefaults.standard.set(Array(expanded),forKey:"folders."+repo.path)
        }
    }
    func revealCurrentFolder(_ name:String?) {
        guard let name else { return }
        var parts = name.split(separator:"/")
        while parts.count > 3 {
            parts.removeLast()
            expanded.insert(parts.joined(separator:"/"))
        }
    }
    var search = ""
    var limit = 300
    @ObservationIgnored var reviewAnchor: String?
    @ObservationIgnored var patchOrigin = NSPoint.zero
    private var watch: Watch?
    @ObservationIgnored private var refreshJob: Task<Void,Never>?
    @ObservationIgnored private var reviewJob: Task<Void,Never>?
    @ObservationIgnored private var patchJob: Task<Void,Never>?
    private var refreshAgain = false
    private var active = false
    @ObservationIgnored var refreshes = 0
    init(path: String) {
        repo = Repository(path)
        expanded = Set(UserDefaults.standard.stringArray(forKey:"folders."+repo.path) ?? [])
        destination = UserDefaults.standard.string(forKey: "target."+repo.path) ?? ""
    }

    var branches: [Reference] { snapshot?.branches ?? [] }
    var selectedRef: Reference? { branches.first { $0.name == source } }
    var targetRef: Reference? { branches.first { $0.name == destination } }
    var canCompare: Bool { source != destination && selectedRef != nil && targetRef != nil && !loading }
    var before: String? { if let comparison { return comparison.base }; return selection?.parents.first }
    var after: String? { comparison?.source.oid ?? selection?.id }

    func activate() {
        guard !active else { return }
        active = true
        guard snapshot != nil else { refresh(); return }
        // Render the cached graph immediately. Avoid starting and cancelling Git processes
        // for every tab passed over during keyboard navigation.
        debounce = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(220)) } catch { return }
            self?.refresh()
        }
    }
    func deactivate() {
        active = false
        debounce?.cancel()
        watch = nil
        refreshJob?.cancel()
        refreshAgain = false
        loading = false
    }
    func refresh(force:Bool = false) {
        guard active, NSApp?.isHidden != true else { return }
        debounce?.cancel()
        debounce = nil
        if loading { refreshAgain = true; return }
        loading = true
        refreshes += 1
        let count = limit, cached = force ? nil : snapshot
        // Start Git reads immediately, even while AppKit is still constructing the first window.
        let worker = Task.detached(priority:.userInitiated) { [repo] in
            try await repo.workspace(count:count,cached:cached)
        }
        refreshJob = Task { [weak self] in
            do {
                let (result, pending, branchSaves, paths, inProgress) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard let self else { return }
                if watch == nil || watched != paths {
                    watched = paths
                    watch = Watch(paths) { [weak self] in
                        Task { @MainActor in
                            guard let self, self.active else { return }
                            self.debounce?.cancel()
                            self.debounce = Task { [weak self] in
                                do { try await Task.sleep(for:.milliseconds(160)) } catch { return }
                                self?.refresh()
                            }
                        }
                    }
                }
                if paused != inProgress { paused = inProgress }
                if integration != nil || pending != nil { integration = pending }
                if !saves.isEmpty || !branchSaves.isEmpty { saves = branchSaves }
                if snapshot?.current.branch != result.current.branch {
                    if snapshot != nil && source == snapshot?.current.branch { source = result.current.branch ?? "" }
                    revealCurrentFolder(result.current.branch)
                }
                if afterWrite {
                    afterWrite = false
                    source = result.current.branch ?? ""
                    if let tip = result.commits.first(where: { $0.id == result.current.oid }) { select(tip) }
                }
                if let comparison { stale = comparison.outdated(in: result.refs) }
                if snapshot == nil {
                    source = result.current.branch ?? result.refs.first(where: { $0.local })?.name ?? ""
                    if !result.refs.contains(where: { $0.name == destination }) {
                        destination = ["refs/heads/master","refs/heads/main","refs/heads/staging"].first {
                            name in name != source && result.refs.contains { $0.name == name }
                        } ?? result.refs.first { $0.local && $0.name != source }?.name ?? ""
                    }
                }
                if snapshot?.current != result.current || snapshot?.trees != result.trees ||
                    snapshot?.refs != result.refs || snapshot?.commits.map(\.id) != result.commits.map(\.id) {
                    snapshot = result
                }
                if selection == nil, comparison == nil, !reading,
                   let first = result.commits.first(where: { $0.id == result.current.oid }) ?? result.commits.first {
                    select(first)
                }
            } catch {
                if Task.isCancelled { return }
                self?.error = error.localizedDescription
                self?.stale = self?.comparison != nil
            }
            guard let self, !Task.isCancelled else { return }
            loading = false
            if refreshAgain { refreshAgain = false; refresh() }
        }
    }

    func reveal(_ ref: Reference) {
        if !ref.tag { source = ref.name }
        guard let commit = snapshot?.commits.first(where: { $0.id == ref.oid }) else {
            error = "This tip is outside the loaded history. Load more rows or compare the branch directly."
            return
        }
        search = ""
        select(commit)
    }
    private func startReview() {
        reviewJob?.cancel()
        closePatch()
        error = nil
        stale = false
        changes = []
        comparison = nil
        reading = true
    }
    func select(_ commit: Commit) {
        startReview()
        selection = commit
        reviewJob = Task { [weak self, repo] in
            do {
                let files = try await read { try repo.changes(from: commit.parents.first, to: commit.id) }
                self?.changes = files
            } catch {
                if Task.isCancelled { return }
                self?.error = error.localizedDescription
            }
            self?.reading = false
        }
    }
    func compare() {
        guard canCompare, let from = selectedRef, let to = targetRef else { return }
        startReview()
        UserDefaults.standard.set(to.name, forKey: "target."+repo.path)
        selection = nil
        reviewJob = Task { [weak self, repo] in
            do {
                let review = try await read { try repo.compare(from, into: to) }
                guard let self else { return }
                comparison = review
                changes = review.files
                stale = review.outdated(in: snapshot?.refs ?? [])
            } catch {
                if Task.isCancelled { return }
                self?.error = error.localizedDescription
            }
            self?.reading = false
        }
    }
    func closePatch() {
        patchJob?.cancel()
        patchOrigin = .zero
        file = nil
        patch = []
    }
    func show(_ change: Change) {
        guard let after else { return }
        closePatch()
        file = change
        patchJob = Task { [weak self, before, repo] in
            do {
                let lines = try await read {
                    let text = try repo.patch(from: before, to: after, path: change.path)
                    return text.replacingOccurrences(of:"\r\n",with:"\n").split(separator: "\n", omittingEmptySubsequences: false).map { line in
                        line.utf8.count > 8192 ? String(decoding: line.utf8.prefix(8192), as: UTF8.self) + " … [line clipped]" : String(line)
                    }
                }
                self?.patch = lines
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription; self?.file = nil }
            }
        }
    }
}

@MainActor @Observable final class Workspace {
    var captureScheme: ColorScheme?
    let started = DispatchTime.now().uptimeNanoseconds
    var tabs: [Session] = []
    var active: Session?
    var picker = false
    var openError: String?
    let demo = ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"]
    init() {
        let paths = demo?.components(separatedBy: ":") ?? UserDefaults.standard.stringArray(forKey: "repositories") ?? []
        tabs = paths.map { Session(path: $0) }
        let last = demo == nil ? UserDefaults.standard.string(forKey: "lastTab") : nil
        focus(tabs.first { $0.repo.path == last } ?? tabs.first)
    }
    func focus(_ tab: Session?) {
        guard active !== tab else { return }
        active?.deactivate()
        active = tab
        tab?.activate()
        if demo == nil { UserDefaults.standard.set(tab?.repo.path, forKey: "lastTab") }
    }
    func remember() {
        if demo == nil { UserDefaults.standard.set(tabs.map { $0.repo.path }, forKey: "repositories") }
    }
    func open(_ path: String) {
        Task {
            do {
                let root = try await read { try Repository(path).root() }
                if let existing = tabs.first(where: { $0.repo == root }) { focus(existing); return }
                let tab = Session(path: root.path)
                tabs.append(tab)
                focus(tab)
                remember()
            } catch { openError = error.localizedDescription }
        }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open Repository"
        panel.message = "Choose trusted local Git checkouts. Explicit merge and switch actions can run Git hooks, filters and credential helpers."
        panel.begin { [weak self] response in
            if response == .OK { for url in panel.urls { self?.open(url.path) } }
        }
    }
    func close(_ tab: Session) {
        guard tab.busy == nil, let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: i)
        if active === tab { focus(tabs.isEmpty ? nil : tabs[min(i,tabs.count-1)]) }
        remember()
    }
}
