import AppKit

/// 仅封装 AppKit API 的版本差异，调用方不需要感知部署目标。
@MainActor
enum AppKitCompatibility {
    static func setDoubleTapShortcutBadge(_ text: String, on item: NSMenuItem) {
        if #available(macOS 14.0, *) {
            item.badge = NSMenuItemBadge(string: text)
        } else {
            // Ventura 没有菜单徽标，保留文字而不伪造单次按键。
            item.title += "  \(text)"
        }
    }

    static func activateCurrentApplication() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
