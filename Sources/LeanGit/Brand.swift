import AppKit
import SwiftUI

enum LeanBrand {
    // Match brand/marketing/tokens.json. Semantic diff and warning colors stay native.
    static let cobalt = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua {
            NSColor(srgbRed: 137/255, green:185/255, blue:1, alpha:1)
        } else {
            NSColor(srgbRed:36/255, green:84/255, blue:207/255, alpha:1)
        }
    }
    static let accent = Color(nsColor:cobalt)
}

struct LeanMark: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable().interpolation(.high).frame(width:size,height:size)
            .accessibilityHidden(true)
    }
}
