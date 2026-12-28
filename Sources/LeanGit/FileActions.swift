import AppKit
import SwiftUI
import GitCore

struct FilePathLabel: View {
    let path: String

    var body: some View {
        let directory = (path as NSString).deletingLastPathComponent
        VStack(alignment:.leading,spacing:2) {
            Text((path as NSString).lastPathComponent)
            if !directory.isEmpty {
                let prefix = directory.split(separator:"/").prefix(2).joined(separator:"/")
                let tail = String(directory.dropFirst(prefix.count))
                Text("\(Text(prefix).bold())\(Text(tail).foregroundStyle(.secondary))")
                    .font(.caption)
            }
        }
        .lineLimit(1).truncationMode(.middle)
    }
}

/// Construct only when a menu opens. History can contain thousands of paths
/// that do not exist on the current branch.
struct FileActions: View {
    let tab: Session
    let path: String

    var body: some View {
        let url = tab.repo.workingFile(path)
        let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.mattivilola.leanvscode")
        Section("Working Copy") {
            Button("Open in Lean VS Code",systemImage:"chevron.left.forwardslash.chevron.right") {
                guard let editor, let file = tab.repo.workingFile(path) else { return }
                Task { @MainActor in
                    do {
                        _ = try await NSWorkspace.shared.open([file],withApplicationAt:editor,configuration:.init())
                    } catch { tab.error = error.localizedDescription }
                }
            }.disabled(url == nil || editor == nil)
            Button("Reveal in Finder",systemImage:"folder") {
                if let file = tab.repo.workingFile(path) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            }.disabled(url == nil)
        }
        Divider()
        Button("Copy Relative Path",systemImage:"doc.on.doc") { copyText(path) }
        Button("Copy Absolute Path",systemImage:"doc.on.doc") { copyText(tab.repo.path+"/"+path) }
        Button("Copy File Name",systemImage:"doc") { copyText((path as NSString).lastPathComponent) }
    }
}
