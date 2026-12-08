import SwiftUI
import AppKit

/// Developer aid for README screenshots. Launch with
/// OPENBOOK_SNAPSHOT=/path/to/file.png [OPENBOOK_SELECT=<notebook id | gems | settings | style>]
/// and the app saves an image of its own window, without needing screen-recording permission.
enum DevSnapshot {
    @MainActor
    static func runIfRequested(_ store: AppStore) async {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["OPENBOOK_SNAPSHOT"], !path.isEmpty else { return }
        if let id = env["OPENBOOK_SELECT"], !id.isEmpty {
            switch id {
            case "settings": store.selection = .settings
            case "gems": store.selection = .gems
            case "style": store.selection = .style
            default: store.selection = .notebook(id)
            }
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.height > 300 }) else { return }
        window.setContentSize(NSSize(width: 1440, height: 880))
        window.center()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        guard let content = window.contentView else { return }
        let view = content.superview ?? content
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
