import AppKit
import GitCore
import SwiftUI

@MainActor func windowOnScreen() -> Bool {
    // The demo harness captures our window even when another app covers it.
    let env = ProcessInfo.processInfo.environment
    if env["LEANGIT_FIXTURES"] != nil && env["LEANGIT_CAPTURE"] != nil { return true }
    guard let app = NSApp, !app.isHidden else { return false }
    return app.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
}

private struct Loaded: Sendable {
    let copy: WorkingCopy
    let tracking: Tracking?
    // Nil when unchanged.
    let staged: Patch?
    let messages: [String]?
    let target: Edit.ID?
    let preview: Result<EditPreview,any Error>?

    init(_ repo:Repository, previous:WorkingCopy?, shown:Edit.ID?, selectFirst:Bool) throws {
        let copy = try repo.workingCopy()
        self.copy = copy
        tracking = try repo.tracking(copy.branch)
        staged = copy.stagedPatch == previous?.stagedPatch ? nil : Patch(copy.stagedPatch)
        messages = copy.branch == previous?.branch ? nil : (try? repo.recentMessages(copy.branch)) ?? []
        let first = selectFirst && !copy.edits.contains(where:\.staged) ? copy.edits.first?.id : nil
        let target = shown ?? first
        self.target = target
        preview = copy.edits.first { $0.id == target }.map { edit in Result { try repo.preview(edit,in:copy) } }
    }
}

/// The uncommitted work of one tab. It outlives the view, so leaving Changes or switching tabs loses nothing.
@MainActor @Observable final class WorkingChanges {
    @ObservationIgnored weak var tab: Session?
    private(set) var copy: WorkingCopy?
    private(set) var selection = Set<Edit.ID>()
    private(set) var shown: EditPreview?
    private(set) var previewFailure: String?
    var hunk = 0
    private(set) var messages:[String] = []
    private(set) var staged = Patch()
    private(set) var reviewing = false
    /// A review was dropped because the staged changes moved under it.
    private(set) var outdated = false
    private(set) var failure: String?
    private(set) var reloading = false
    private(set) var badge: Overview?

    @ObservationIgnored private var job: Task<Void,Never>?
    @ObservationIgnored private var waiting: Task<Void,Never>?
    @ObservationIgnored private var previewJob: Task<Void,Never>?
    @ObservationIgnored private var staleJob: Task<Void,Never>?
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var pace = RefreshPace()
    @ObservationIgnored private var again = false
    @ObservationIgnored private var skipped = false
    @ObservationIgnored private var urgent = false
    @ObservationIgnored private var selectFirst = false

    // A visible staged patch is not permission to commit. Only Review Staged arms the shortcut.
    var showingStaged: Bool {
        reviewing || (selection.isEmpty && copy?.stagedPatch.isEmpty == false && copy?.conflicts == false && failure == nil)
    }

    func open() {
        selectFirst = true
        refresh(urgently:true)
    }

    func select(_ ids:Set<Edit.ID>) {
        guard ids != selection else { return }
        selection = ids
        reviewing = false
        outdated = false
        loadPreview()
    }

    func review() {
        selection = []
        loadPreview()
        outdated = false
        reviewing = true
    }

    func cancel() {
        job?.cancel()
        job = nil
        waiting?.cancel()
        waiting = nil
        previewJob?.cancel()
        staleJob?.cancel()
        // The old preview no longer belongs to the selection. The next refresh reads it again.
        if reading { shown = nil; reading = false }
        reloading = false
        again = false
        skipped = false
    }

    /// Catches up after the window was out of sight, and shortens a pause set while the app was inactive.
    func resume() {
        if skipped || waiting != nil { refresh() }
    }

    func refresh(urgently:Bool = false) {
        guard let tab, tab.active else { return }
        if urgently { urgent = true }
        waiting?.cancel()
        waiting = nil
        if urgently {
            job?.cancel()
            job = nil
        } else if job != nil {
            again = true
            return
        }
        if !urgent && !windowOnScreen() { skipped = true; return }
        var delay = urgent ? .zero : pace.wait(at:.now,active:NSApp?.isActive == true)
        // A write refreshes when it ends. Other operations may not, so look again.
        if tab.busy != nil { delay = max(delay,.milliseconds(250)) }
        guard delay > .zero else { run(tab); return }
        waiting = Task { [weak self] in
            do { try await Task.sleep(for:delay) } catch { return }
            self?.waiting = nil
            self?.refresh()
        }
    }

    private func run(_ tab:Session) {
        let priority:TaskPriority = urgent ? .userInitiated : .utility
        let open = tab.changesOpen, repo = tab.repo
        let previous = copy, target = selection.count == 1 ? selection.first : nil
        let first = selectFirst && selection.isEmpty
        let began = ContinuousClock.now
        if open && urgent { reloading = true }
        urgent = false
        again = false
        skipped = false
        job = Task { [weak self] in
            do {
                if open {
                    let loaded = try await read(priority:priority) {
                        try Loaded(repo,previous:previous,shown:target,selectFirst:first)
                    }
                    self?.apply(loaded)
                } else {
                    let overview = try await read(priority:priority) { try repo.overview() }
                    self?.publish(overview)
                    self?.succeeded()
                }
            } catch {
                if Task.isCancelled { return }
                self?.fail(error)
            }
            guard let self, !Task.isCancelled else { return }
            pace.finished(from:began,to:.now)
            job = nil
            if reloading { reloading = false }
            if again { again = false; refresh() }
        }
    }

    /// Badges of a tab that is not open.
    func refreshBadge() async {
        guard let tab else { return }
        let repo = tab.repo
        do {
            let overview = try await read(priority:.utility) { try repo.overview() }
            if !tab.active { publish(overview) }
        } catch {
            if !Task.isCancelled && !tab.active { publish(nil) }
        }
    }

    // Assign only what differs, so a refresh that finds nothing new redraws nothing.
    private func publish(_ overview:Overview?) {
        if badge != overview { badge = overview }
    }
    private func publish(_ fresh:WorkingCopy, _ patch:Patch?) {
        if let patch { staged = patch }
        if copy != fresh { copy = fresh }
    }
    private func succeeded() {
        if failure != nil { failure = nil }
    }
    private func fail(_ error:any Error) {
        let message = error.localizedDescription
        if failure != message { failure = message }
        if reviewing { reviewing = false }
        publish(nil)
    }

    private func apply(_ loaded:Loaded) {
        let fresh = loaded.copy
        succeeded()
        publish(fresh.overview(tracking:loaded.tracking))
        if reviewing, let copy, !fresh.sameIndex(as:copy) {
            reviewing = false
            outdated = true
        }
        publish(fresh,loaded.staged)
        if let value = loaded.messages, value != messages { messages = value }
        if selectFirst {
            selectFirst = false
            if selection.isEmpty, !reviewing, let target = loaded.target { selection = [target] }
        }
        prune()
        // A read the user started meanwhile is newer than this one.
        if !reading, let target = loaded.target, selection == [target], let result = loaded.preview { show(result) }
        reloadPreviewIfMissing()
    }

    private func prune() {
        let present = Set(copy?.edits.map(\.id) ?? [])
        guard !selection.isSubset(of:present) else { return }
        selection.formIntersection(present)
        loadPreview()
    }

    private func reloadPreviewIfMissing() {
        if !reading && selection.count == 1 && previewFailure == nil && shown?.edit.id != selection.first { loadPreview() }
    }

    private func show(_ result:Result<EditPreview,any Error>) {
        switch result {
        case .success(let preview):
            if previewFailure != nil { previewFailure = nil }
            if shown?.edit.id != preview.edit.id { hunk = 0 }
            if shown?.matches(preview) != true { shown = preview }
            let last = max(0,preview.hunks.count-1)
            if hunk > last { hunk = last }
        case .failure(let error):
            let message = error.localizedDescription
            if previewFailure != message { previewFailure = message }
            if shown != nil { shown = nil }
        }
    }

    private func loadPreview() {
        previewJob?.cancel()
        previewFailure = nil
        guard let tab, let copy, selection.count == 1, let edit = copy.edits.first(where:{ selection.contains($0.id) }) else {
            staleJob?.cancel()
            reading = false
            shown = nil
            return
        }
        // As Session.select: keep the old preview for quick reads, and do not extend a pending deadline.
        if !reading {
            staleJob = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
                if !Task.isCancelled { self?.shown = nil }
            }
        }
        reading = true
        previewJob = Task { [weak self, repo = tab.repo] in
            let result:Result<EditPreview,any Error>
            do { result = .success(try await read { try repo.preview(edit,in:copy) }) }
            catch { result = .failure(error) }
            guard let self, !Task.isCancelled else { return }
            staleJob?.cancel()
            reading = false
            show(result)
        }
    }

    private func write<T:Sendable>(_ label:String, _ body:@escaping @Sendable (Repository) throws -> T,
                                   done:@escaping @MainActor (Session,T) -> Void) {
        guard let tab, tab.busy == nil else { return }
        tab.busy = label
        tab.error = nil
        // A refresh that began before the write must not overwrite its result.
        cancel()
        Task {
            var failed = false
            do {
                let value = try await Task.detached(priority:.userInitiated) { [repo = tab.repo] in try body(repo) }.value
                done(tab,value)
            } catch {
                tab.error = error.localizedDescription
                failed = true
                // A failed write disarms the commit. The selection stays.
                reviewing = false
            }
            tab.busy = nil
            refresh(urgently:failed)
        }
    }

    /// Stages or unstages edits from one side.
    func move(_ edits:[Edit], hunk:Int? = nil, line:Int? = nil) {
        guard let copy, let first = edits.first else { return }
        // A single edit on screen is staged only if it still reads as reviewed.
        let reviewed = edits.count == 1 && shown?.edit == first && shown?.diff.isEmpty == false ? shown : nil
        guard reviewed != nil || (hunk == nil && line == nil) else { return }
        update(first.staged ? "Unstaging…" : "Staging…",copy:copy,edits:edits) { repo in
            try reviewed.map { try repo.changeIndex(copy,preview:$0,hunk:hunk,line:line) }
                ?? repo.changeIndex(copy,edits:edits)
        }
    }

    func discard(_ snapshot:WorkingCopy, preview:EditPreview, hunk:Int?) {
        guard selection == [preview.edit.id], shown?.matches(preview) == true, copy?.sameIndex(as:snapshot) == true else {
            tab?.error = "Changes moved. Review the file again before discarding."
            return
        }
        let message = preview.edit.status == "D" ? "Restored file from the index" :
            (hunk == nil ? "Discarded file changes" : "Discarded hunk")+" · Copy saved in Discarded Files"
        update("Discarding…",copy:snapshot,edits:[preview.edit],notice:message) {
            try $0.discard(snapshot,preview:preview,hunk:hunk)
        }
    }

    func showDiscardedFiles() {
        tab?.perform("Finding discarded files…",{ repo in
            let folder = try repo.discardedFiles()
            guard FileManager.default.fileExists(atPath:folder.path) else {
                throw GitFailure("No discarded files saved for this checkout.")
            }
            return folder
        }) { folder in NSWorkspace.shared.open(folder) }
    }

    private func update(_ label:String,copy:WorkingCopy,edits:[Edit],notice:String? = nil,
                        change:@escaping @Sendable (Repository) throws -> WorkingCopy) {
        let selected = selection
        write(label,{ repo in
            let fresh = try change(repo)
            // Read what comes next before publishing, so the view moves there in one update.
            let handled = !selected.isEmpty && selected.isSubset(of:edits.map(\.id))
            let next = handled ? fresh.following(edits,in:copy) : nil
            let preview = next.map { edit in Result { try repo.preview(edit,in:fresh) } }
            return (fresh,Patch(fresh.stagedPatch),handled,next?.id,preview)
        }) { [self] _,value in
            let (fresh,patch,handled,next,preview) = value
            if let notice { tab?.notice = notice }
            succeeded()
            publish(fresh.overview(tracking:badge?.tracking))
            publish(fresh,patch)
            reviewing = false
            outdated = false
            // The selection may have moved while Git was writing.
            guard handled && selection == selected else {
                prune()
                reloadPreviewIfMissing()
                return
            }
            previewJob?.cancel()
            staleJob?.cancel()
            reading = false
            selection = next.map { [$0] } ?? []
            if let preview { show(preview) } else { shown = nil; previewFailure = nil }
        }
    }

    func commit(_ amend:Bool) {
        guard let tab, let copy else { return }
        let message = tab.draft
        write("Committing…",{ repo in
            let id = try repo.commit(copy,message:message,amend:amend)
            // The commit exists even if reading the checkout afterwards fails.
            let fresh = try? repo.workingCopy()
            return (id,fresh,fresh.map { Patch($0.stagedPatch) },fresh.flatMap { try? repo.recentMessages($0.branch) })
        }) { [self] tab,value in
            let (id,fresh,patch,recent) = value
            tab.notice = (amend ? "Amended " : "Committed ")+String(id.prefix(9))
            tab.draft = ""
            reviewing = false
            outdated = false
            if let fresh {
                publish(fresh.overview(tracking:badge?.tracking))
                publish(fresh,patch)
                prune()
            }
            if let recent { messages = recent }
            tab.afterWrite = true
            tab.refresh()
        }
    }
}
