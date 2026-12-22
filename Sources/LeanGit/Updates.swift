import AppKit
import Sparkle
import SwiftUI

@MainActor @Observable final class Updates {
    private var controller: SPUStandardUpdaterController?
    var checks = false
    var install = false
    var failure: String?
    var available: Bool { controller != nil }

    func start() {
        guard controller == nil,
              Bundle.main.object(forInfoDictionaryKey:"LeanGitRelease") as? Bool == true,
              ProcessInfo.processInfo.environment["LEANGIT_FIXTURES"] == nil else { return }
        let app = SPUStandardUpdaterController(startingUpdater:false,updaterDelegate:nil,userDriverDelegate:nil)
        do {
            try app.updater.start()
            controller = app
            checks = app.updater.automaticallyChecksForUpdates
            install = app.updater.automaticallyDownloadsUpdates
        } catch { failure = "Could not start updates. " + error.localizedDescription }
    }
    func check() { controller?.checkForUpdates(nil) }
    func enableChecks(_ value:Bool) {
        controller?.updater.automaticallyChecksForUpdates = value
        checks = value
    }
    func enableDownloads(_ value:Bool) {
        controller?.updater.automaticallyDownloadsUpdates = value
        install = value
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard workspace?.tabs.contains(where: { $0.busy != nil }) == true else { return .terminateNow }
        let warning = NSAlert()
        warning.messageText = "Git is still working"
        warning.informativeText = "Wait for the current operation to finish before quitting or updating."
        warning.runModal()
        return .terminateCancel
    }
}
