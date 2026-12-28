import AppKit
import SwiftUI

/// One reminder per Mac user, shared by every repository and app version.
@MainActor @Observable final class SupportReminder {
    static let page = URL(string:"https://buymeacoffee.com/mattivilola")!
    private let defaults: UserDefaults
    var showing = false
    private(set) var returning: Bool
    private(set) var stopped: Bool
    private(set) var openFailed = false

    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        stopped = defaults.bool(forKey:"support.stopped")
        returning = defaults.bool(forKey:"support.returning")
    }

    /// Count foreground days with a loaded repository, not launches or tab changes.
    func check(at date:Date, canAsk:Bool, calendar:Calendar = .current) {
        guard !showing, !stopped else { return }
        let today = calendar.startOfDay(for:date)
        var days = defaults.integer(forKey:"support.days")
        if days < 5 && today > (defaults.object(forKey:"support.lastDay") as? Date ?? .distantPast) {
            days += 1
            defaults.set(days,forKey:"support.days")
            defaults.set(today,forKey:"support.lastDay")
        }
        guard canAsk else { return }
        // If Lean Git quit while the browser was open, resume the confirmation once.
        if returning || (days >= 5 && date >= (defaults.object(forKey:"support.next") as? Date ?? .distantPast)) {
            present(at:date,calendar:calendar)
        }
    }

    func present(at date:Date = .now, calendar:Calendar = .current) {
        if !stopped {
            defaults.set(calendar.date(byAdding:.day,value:30,to:date),forKey:"support.next")
        }
        openFailed = false
        showing = true
    }

    func donate(open:(URL) -> Bool) {
        guard open(Self.page) else { openFailed = true; return }
        // Leave the sheet in place behind the browser. Opening a URL says nothing about payment.
        openFailed = false
        returning = true
        if !stopped { defaults.set(true,forKey:"support.returning") }
    }

    func dismiss(stop:Bool = false) {
        if stop {
            stopped = true
            defaults.set(true,forKey:"support.stopped")
        }
        defaults.removeObject(forKey:"support.returning")
        returning = false
        showing = false
    }
}

extension Workspace {
    var canPresentSupport: Bool {
        !picker && openError == nil && active?.sheet == nil && !tabs.contains { $0.busy != nil }
    }

    var canAskForSupport: Bool {
        guard canPresentSupport, let tab = active, tab.snapshot != nil else { return false }
        return !tab.loading && !tab.reading && !tab.afterWrite && !tab.paused &&
            !tab.changesOpen && tab.comparison == nil && tab.branchAction == nil && tab.file == nil &&
            tab.error == nil && tab.integration == nil && tab.saves.isEmpty &&
            tab.search.isEmpty && tab.filter.isEmpty && tab.working.badge?.conflicts != true
    }
}

struct SupportPresentation: ViewModifier {
    let work: Workspace
    let support: SupportReminder
    @Environment(\.appearsActive) private var foreground

    func body(content:Content) -> some View {
        let active = foreground && work.active?.snapshot != nil
        content
            .task(id:active) {
                guard active, work.demo == nil else { return }
                // A single check on launch or activation. Never poll, or wait for a Git operation to end.
                do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
                guard NSApp.isActive, let window = NSApp.mainWindow, window.isKeyWindow,
                      window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                support.check(at:.now,canAsk:work.canAskForSupport)
            }
            .sheet(isPresented:Binding(get:{ support.showing },set:{ if !$0 { support.dismiss() } })) {
                SupportSheet(support:support)
            }
    }
}

private struct SupportSheet: View {
    let support: SupportReminder

    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(alignment:.top,spacing:16) {
                LeanMark(size:62)
                VStack(alignment:.leading,spacing:8) {
                    if support.returning {
                        Text("Thanks for considering it!").font(.title2.bold())
                        Text("If you donated, thank you! You can turn off reminders on this Mac below. Lean Git doesn’t track payments.")
                    } else {
                        Text("Enjoying Lean Git?").font(.title2.bold())
                        Text("Lean Git is free and open source. If it saves you time, you can buy me a coffee or a beer. Every donation helps me keep improving it.")
                        Text("Thanks, Matti").foregroundStyle(.secondary)
                    }
                    if support.openFailed {
                        Text("Couldn’t open your browser. You can copy the link below.").foregroundStyle(.orange)
                        Text(verbatim:SupportReminder.page.absoluteString).textSelection(.enabled)
                    }
                }
                .fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack(spacing:12) {
                if !support.stopped && !support.returning {
                    Button("Don’t Ask Again") { support.dismiss(stop:true) }.buttonStyle(.link)
                }
                Spacer()
                Button(support.stopped ? "Close" : "Not Now") { support.dismiss() }
                    .keyboardShortcut(.cancelAction)
                if support.returning {
                    if !support.stopped {
                        Button("I Donated — Don’t Ask Again") { support.dismiss(stop:true) }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    Button("Donate Now",systemImage:"cup.and.saucer.fill") {
                        support.donate { NSWorkspace.shared.open($0) }
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Open Buy Me a Coffee in your browser")
                }
            }
        }
        .padding(24).frame(width:460)
    }
}
