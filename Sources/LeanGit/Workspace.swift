import AppKit
import CoreServices
import GitCore
import SwiftUI

private final class Watch {
    var stream: FSEventStreamRef?
    let changed: @Sendable () -> Void
    let ignored:[String]
    private func receive(_ count:Int,_ paths:UnsafeMutableRawPointer,_ flags:UnsafePointer<FSEventStreamEventFlags>) {
        let names = paths.assumingMemoryBound(to:UnsafePointer<CChar>.self)
        for i in 0..<count {
            let event = String(cString:names[i])
            if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 ||
               !ignored.contains(where:{ event.hasPrefix($0) }) {
                changed()
                return
            }
        }
    }
    init(_ paths: [String], ignoring: [String], changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        ignored = ignoring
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

// FSEvents reports real paths, which URL standardization shortens.
private func realPath(_ path:String) -> String {
    guard let resolved = realpath(path,nil) else { return path }
    defer { free(resolved) }
    return String(cString:resolved)
}

@MainActor
func read<T: Sendable>(priority:TaskPriority = .userInitiated,_ operation: @escaping @Sendable () throws -> T) async throws -> T {
    let worker = Task.detached(priority: priority, operation: operation)
    return try await withTaskCancellationHandler {
        let value = try await worker.value
        try Task.checkCancellation()
        return value
    } onCancel: { worker.cancel() }
}

/// Search indexes are only valid for the snapshot they were computed on, so they travel together.
struct HistoryFilter: Sendable {
    let snapshot: Snapshot
    let query: String
    let indexes: [Int]
}

@MainActor @Observable final class Session: Identifiable {
    // One memory budget for all tabs.
    private static let cache = ReviewCache()
    let id = UUID()
    let repo: Repository
    var snapshot: Snapshot? {
        didSet {
            if !search.isEmpty { searchHistory() }
            if !filter.isEmpty { filterBranches() }
        }
    }
    @ObservationIgnored var activity: (head: String, refs: [Reference], times: [Int], sampled: Date)?
    var sheet: OperationSheet?
    var mergeProgress: MergeProgress?
    var remoteActivity: RemoteActivity?
    var recentFetchBranch: String?
    @ObservationIgnored var fetchExpiry: Task<Void,Never>?
    var busy: String? {
        didSet {
            guard (busy == nil) != (oldValue == nil) else { return }
            if busy != nil { mergeProgress = nil }
            slowJob?.cancel()
            guard busy != nil else { if slow { slow = false }; return }
            slowJob = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                if !Task.isCancelled { self?.slow = true }
            }
        }
    }
    /// The operation outlasted a blink. Controls dim on this, or every stage would make them flicker.
    /// Actions check `busy` themselves.
    private(set) var slow = false
    @ObservationIgnored private var slowJob: Task<Void,Never>?
    var notice: String? {
        didSet { if busy == nil { mergeProgress = nil } }
    }
    var saves: [BranchSave] = []
    var integration: Integration?
    var afterWrite = false
    var paused = false
    var selection: Commit?
    var branchAction: BranchAction?
    var source = ""
    var destination = ""
    var comparison: Comparison?
    var ledger: ReviewLedger?
    var inboxDestination:String?
    var inboxQuery = ""
    var inboxAll = false
    var includeReviewed = false
    var reviewQueue:ReviewQueue?
    private var reviewTargets: [String:String] = [:]
    private var savedPair: [String] = []

    func rememberBranches(_ from:Reference, _ to:Reference) {
        guard let owner = snapshot?.current.branch, from.local, to.local else { return }
        savedPair = [owner,from.name,to.name]
        if ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil {
            UserDefaults.standard.set(savedPair,forKey:"branchPair."+repo.path)
        }
    }

    func chooseBranches(_ action:BranchAction) {
        guard let snapshot else { return }
        if action == .merge && (selectedRef?.local != true || targetRef?.local != true || source == destination) {
            (source,destination) = snapshot.branchPair(saved:savedPair,preferredTarget:nil)
        }
        branchAction = action
    }

    func leaveBranchActions() {
        branchAction = nil
        if comparison != nil || (reading && selection == nil) { endComparison() }
    }

    func reviewTarget(_ ref:Reference) -> Reference? {
        snapshot?.reviewTarget(for:ref, remembered:reviewTargets[ref.name])
    }
    func review(_ ref:Reference) {
        guard let target = reviewTarget(ref) else { return }
        source = ref.name
        destination = target.name
        compare(remember:false)
    }
    func allChanges() {
        guard let comparison else { return }
        reviewJob?.cancel()
        staleJob?.cancel()
        closePatch()
        selection = nil
        changes = comparison.files
        error = nil
        reading = false
    }
    func endComparison() {
        if let snap = snapshot, let tip = snap.commits.first(where:{ $0.id == snap.current.oid }) ?? snap.commits.first {
            select(tip)
        } else {
            startReview()
            staleJob?.cancel()
            selection = nil
            changes = []
            reading = false
        }
    }
    var stale = false
    var changes: [Change] = []
    var file: Change?
    var patch = Patch()
    var loading = false
    var reading = false
    var error: String?
    var filter = "" { didSet { if filter != oldValue { filterBranches() } } }
    private(set) var branchMatches: BranchMatches?
    var sidebar = SidebarLayout() {
        didSet {
            guard sidebar != oldValue, ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil else { return }
            sidebar.save(checkout:repo.path)
        }
    }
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
    var search = "" { didSet { if search != oldValue { searchHistory() } } }
    private(set) var historyFilter: HistoryFilter?
    var findRequested = false
    var limit = 300
    @ObservationIgnored var reviewAnchor: String?
    @ObservationIgnored var patchOrigin = NSPoint.zero
    private var watch: Watch?
    @ObservationIgnored private var treeWatch: Watch?
    @ObservationIgnored private var refreshJob: Task<Void,Never>?
    @ObservationIgnored private var reviewJob: Task<Void,Never>?
    @ObservationIgnored private var patchJob: Task<Void,Never>?
    @ObservationIgnored private var staleJob: Task<Void,Never>?
    @ObservationIgnored private var preloadJob: Task<Void,Never>?
    @ObservationIgnored private var searchJob: Task<Void,Never>?
    @ObservationIgnored private var filterJob: Task<Void,Never>?
    @ObservationIgnored private var lastSelect: ContinuousClock.Instant?
    private var refreshAgain = false
    private(set) var active = false
    let working = WorkingChanges()
    var changesOpen = false
    @ObservationIgnored var refreshes = 0
    @ObservationIgnored var firstRead: (start:Date,ready:Date,delivered:Date)?
    typealias FileRead = Task<[Change],Error>
    init(path: String) {
        repo = Repository(path)
        if ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil {
            sidebar = SidebarLayout(checkout:repo.path)
        }
        expanded = Set(UserDefaults.standard.stringArray(forKey:"folders."+repo.path) ?? [])
        reviewTargets = UserDefaults.standard.dictionary(forKey:"reviewTargets."+repo.path) as? [String:String] ?? [:]
        destination = UserDefaults.standard.string(forKey: "target."+repo.path) ?? ""
        savedPair = UserDefaults.standard.stringArray(forKey:"branchPair."+repo.path) ?? []
        working.tab = self
    }

    func openChanges() {
        guard currentBranch != nil, busy == nil else { return }
        sheet = nil
        changesOpen = true
        working.open()
    }
    /// Opens a panel unless an operation is running.
    func present(_ panel:OperationSheet) {
        if busy == nil { sheet = panel }
    }
    /// Escape leaves Changes first. An open history patch stays behind it.
    func back() {
        if changesOpen { changesOpen = false }
        else if file != nil { closePatch() }
        else { leaveBranchActions() }
    }

    var branches: [Reference] { snapshot?.branches ?? [] }
    var selectedRef: Reference? { snapshot?.branch(named:source) }
    var targetRef: Reference? { snapshot?.branch(named:destination) }
    var reviewMismatch:Bool {
        guard let comparison else { return false }
        return source != comparison.source.name || destination != comparison.target.name
    }
    var canCompare: Bool { source != destination && selectedRef != nil && targetRef != nil }
    var canPreviewMerge: Bool {
        canCompare && selectedRef?.local == true && targetRef?.local == true &&
        !slow && !stale && !reading && !reviewMismatch && comparison?.count != 0
    }
    func previewSelectedMerge() {
        if canPreviewMerge, let from = selectedRef, let to = targetRef { mergePreview(from,to) }
    }
    var before: String? { if selection == nil, let comparison { return comparison.base }; return selection?.parents.first }
    var after: String? { selection?.id ?? comparison?.source.oid }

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
        preloadJob?.cancel()
        watch = nil
        treeWatch = nil
        working.cancel()
        refreshJob?.cancel()
        refreshAgain = false
        loading = false
    }
    func refresh(force:Bool = false) {
        if force { Self.cache.removeAll() }
        guard active, NSApp?.isHidden != true else { return }
        debounce?.cancel()
        debounce = nil
        // The first status walk can visit every file in a large checkout. Let history go first.
        let opening = snapshot == nil
        if !opening || force { working.refresh(urgently:force) }
        if loading { refreshAgain = true; return }
        loading = true
        refreshes += 1
        let count = limit, cached = force ? nil : snapshot
        // Start Git reads immediately, even while AppKit is still constructing the first window.
        let worker = Task.detached(priority:.userInitiated) { [repo] in
            let start = Date()
            let data = try await repo.workspace(count:count,cached:cached)
            let graph = data.0
            // Start the inspector read while AppKit is still building the window. Never hold
            // up the graph for a large diff and never read a moving symbolic HEAD here.
            let initial = opening ? graph.commits.first(where:{ $0.id == graph.current.oid }) ?? graph.commits.first : nil
            let files = initial.map { commit in
                Task.detached(priority:.userInitiated) {
                    try repo.changes(from:commit.parents.first,to:commit.id)
                }
            }
            return (data, files, start, Date())
        }
        refreshJob = Task { [weak self] in
            do {
                let ((result, pending, branchSaves, paths, inProgress), initialFiles, start, ready) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                guard !Task.isCancelled, let self else { initialFiles?.cancel(); return }
                if opening { firstRead = (start,ready,Date()) }
                if watch == nil || watched != paths {
                    watched = paths
                    watch = Watch(paths,ignoring:paths.flatMap { [$0+"/objects/",$0+"/logs/"] }) { [weak self] in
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
                if treeWatch == nil {
                    // The Git directory has its own stream above.
                    treeWatch = Watch([repo.path],ignoring:[realPath(repo.path)+"/.git/"]) { [weak self] in
                        Task { @MainActor in self?.working.refresh() }
                    }
                }
                working.resume()
                if paused != inProgress { paused = inProgress }
                if integration != nil || pending != nil { integration = pending }
                if !saves.isEmpty || !branchSaves.isEmpty { saves = branchSaves }
                if snapshot?.current.branch != result.current.branch {
                    if snapshot != nil && source == snapshot?.current.branch { source = result.current.branch ?? "" }
                    revealCurrentFolder(result.current.branch)
                }
                if afterWrite {
                    afterWrite = false
                    branchAction = nil
                    source = result.current.branch ?? ""
                    if let tip = result.commits.first(where: { $0.id == result.current.oid }) {
                        // A new tip after a write must never appear to contain the previous commit's files.
                        changes = []
                        select(tip)
                    }
                }
                if let comparison { stale = comparison.outdated(in: result.refs) }
                if snapshot == nil {
                    (source,destination) = result.branchPair(saved:savedPair,preferredTarget:destination)
                }
                if snapshot?.generation != result.generation {
                    snapshot = result
                }
                if selection == nil, comparison == nil, !reading,
                   let first = result.commits.first(where: { $0.id == result.current.oid }) ?? result.commits.first {
                    select(first,prefetched:initialFiles)
                } else { initialFiles?.cancel() }
                if opening && !force { working.refresh() }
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
        changesOpen = false
        if !ref.tag { source = ref.name }
        guard let commit = snapshot?.commits.first(where: { $0.id == ref.oid }) else {
            error = "This tip is outside the loaded history. Load more rows or compare the branch directly."
            return
        }
        search = ""
        select(commit)
    }
    private func startReview(keepingComparison:Bool = false) {
        reviewJob?.cancel()
        closePatch()
        error = nil
        if !keepingComparison { stale = false; comparison = nil; reviewQueue = nil }
    }
    func select(_ commit: Commit, inComparison:Bool = false, prefetched:FileRead? = nil) {
        let now = ContinuousClock.now
        // A held arrow key should not launch Git for every row it passes.
        let burst = lastSelect.map { now - $0 < .milliseconds(120) } ?? false
        lastSelect = now
        startReview(keepingComparison:inComparison)
        selection = commit
        let before = commit.parents.first, after = commit.id
        if let files = Self.cache.files(repo,before,after) {
            prefetched?.cancel()
            staleJob?.cancel()
            changes = files
            reading = false
            preloadFiles()
            return
        }
        // Keep the previous list for quick loads to avoid a blank frame, but not for slow ones.
        // A pending deadline carries over, so a held arrow key cannot keep extending it.
        if !reading {
            staleJob = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
                if !Task.isCancelled { self?.changes = [] }
            }
        }
        reading = true
        reviewJob = Task { [weak self, repo] in
            do {
                let files: [Change]
                if let prefetched {
                    files = try await withTaskCancellationHandler {
                        try await prefetched.value
                    } onCancel: { prefetched.cancel() }
                    try Task.checkCancellation()
                } else {
                    if burst { try await Task.sleep(for:.milliseconds(80)) }
                    files = try await read { try repo.changes(from: before, to: after) }
                }
                guard let self else { return }
                staleJob?.cancel()
                Self.cache.store(files:files,repo,before,after)
                changes = files
                reading = false
                // The initial selection isn't navigation. Don't compete with first paint
                // by speculatively launching Git for adjacent commits.
                if prefetched == nil { preloadFiles() }
            } catch {
                if Task.isCancelled { return }
                self?.staleJob?.cancel()
                self?.changes = []
                self?.error = error.localizedDescription
                self?.reading = false
            }
        }
    }
    func compare(remember:Bool = true, queue:ReviewQueue? = nil) {
        guard canCompare, let from = selectedRef, let to = targetRef else { return }
        changesOpen = false
        startReview()
        staleJob?.cancel()
        changes = []
        reading = true
        selection = nil
        reviewJob = Task { [weak self, repo] in
            do {
                let review = try await read { try repo.compare(from, into: to) }
                guard let self else { return }
                if remember {
                    rememberBranches(from,to)
                    reviewTargets[from.name] = to.name
                    if ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil {
                        UserDefaults.standard.set(reviewTargets,forKey:"reviewTargets."+repo.path)
                        if from.name == snapshot?.current.branch {
                            UserDefaults.standard.set(to.name,forKey:"target."+repo.path)
                        }
                    }
                }
                loadLedger()
                reviewQueue = queue
                comparison = review
                branchAction = nil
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
        preloadJob?.cancel()
        patchOrigin = .zero
        file = nil
        patch = Patch()
    }
    func show(_ change: Change) {
        // While reading, the visible list may still belong to the previous commit.
        guard !reading, let after else { return }
        closePatch()
        file = change
        let before = before
        if let cached = Self.cache.patch(repo,before,after,change.path) {
            patch = cached
            preloadPatches(around:change)
            return
        }
        patchJob = Task { [weak self, repo] in
            do {
                let loaded = try await read { Patch(try repo.patch(from: before, to: after, path: change.path)) }
                guard let self else { return }
                Self.cache.store(patch:loaded,repo,before,after,change.path)
                patch = loaded
                preloadPatches(around:change)
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription; self?.file = nil }
            }
        }
    }

    /// Read what the next arrow key is likely to ask for. Failures surface when it is actually opened.
    private func preload(_ work:@escaping @MainActor (Session) async -> Void) {
        preloadJob?.cancel()
        guard active else { return }
        preloadJob = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(120)) } catch { return }
            if let self, !Task.isCancelled { await work(self) }
        }
    }
    private func preloadFiles() {
        preload { tab in
            guard let id = tab.selection?.id, let commits = tab.comparison?.incoming ?? tab.historyFilter?.snapshot.commits ?? tab.snapshot?.commits else { return }
            let order = (tab.comparison == nil ? tab.historyFilter?.indexes : nil) ?? Array(commits.indices)
            guard let i = order.firstIndex(where:{ commits[$0].id == id }) else { return }
            for commit in [i+1,i-1].filter(order.indices.contains).map({ commits[order[$0]] }) {
                let repo = tab.repo, before = commit.parents.first
                if Task.isCancelled { return }
                if Self.cache.files(repo,before,commit.id) != nil { continue }
                guard let files = try? await read(priority:.utility, { try repo.changes(from:before,to:commit.id) }) else { continue }
                Self.cache.store(files:files,repo,before,commit.id)
            }
        }
    }
    private func preloadPatches(around change:Change) {
        preload { tab in
            guard let after = tab.after, let i = tab.changes.firstIndex(of:change) else { return }
            let repo = tab.repo, before = tab.before
            for path in [i+1,i-1].filter(tab.changes.indices.contains).map({ tab.changes[$0].path }) {
                if Task.isCancelled { return }
                if Self.cache.patch(repo,before,after,path) != nil { continue }
                guard let loaded = try? await read(priority:.utility, { Patch(try repo.patch(from:before,to:after,path:path)) }) else { continue }
                Self.cache.store(patch:loaded,repo,before,after,path)
            }
        }
    }

    private func searchHistory() {
        searchJob?.cancel()
        guard let snapshot, !search.isEmpty else { historyFilter = nil; return }
        let query = search
        searchJob = derive({ HistoryFilter(snapshot:snapshot,query:query,indexes:try snapshot.search(query)) }) { $0.historyFilter = $1 }
    }
    private func filterBranches() {
        filterJob?.cancel()
        guard let snapshot, !filter.isEmpty else { branchMatches = nil; return }
        let query = filter
        filterJob = derive({ try snapshot.filterBranches(query) }) { $0.branchMatches = $1 }
    }
    private func derive<T:Sendable>(_ work:@escaping @Sendable () throws -> T,
                                    done:@escaping @MainActor (Session,T) -> Void) -> Task<Void,Never> {
        Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(50))
                let value = try await read(work)
                if let self { done(self,value) }
            } catch {}
        }
    }
    func findCommit() {
        changesOpen = false
        closePatch()
        if comparison != nil { endComparison() }
        findRequested = true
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
    @ObservationIgnored private var badgeJob: Task<Void,Never>?
    @ObservationIgnored private var badged: ContinuousClock.Instant?
    @ObservationIgnored private var drawn = false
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
        refreshBadges()
        if demo == nil { UserDefaults.standard.set(tab?.repo.path, forKey: "lastTab") }
    }
    @ObservationIgnored var needsActivationRefresh = false
    func becameActive() {
        // The initial focus already started the repository read. Only a return from
        // another app warrants a second refresh. File watches run independently.
        if needsActivationRefresh, !NSApp.isHidden, let active, active.snapshot != nil, !active.loading {
            active.refresh()
        }
        needsActivationRefresh = false
        active?.working.resume()
        refreshBadges()
    }
    /// The other tabs wait until the first repository has drawn.
    func firstDrawn() {
        guard !drawn else { return }
        drawn = true
        refreshBadges()
    }
    /// Reads the tabs that are not open, one at a time. Nothing polls them.
    func refreshBadges() {
        guard drawn, badgeJob == nil, NSApp?.isHidden != true,
              badged.map({ ContinuousClock.now - $0 > .seconds(15) }) ?? true else { return }
        badgeJob = Task { [weak self, tabs] in
            for tab in tabs where !Task.isCancelled {
                if tab !== self?.active { await tab.working.refreshBadge() }
            }
            if Task.isCancelled { return }
            self?.badged = .now
            self?.badgeJob = nil
        }
    }
    func cancelBadges() {
        badgeJob?.cancel()
        badgeJob = nil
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
