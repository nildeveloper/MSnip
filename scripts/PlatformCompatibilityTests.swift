import AppKit
import Foundation

@main
@MainActor
struct PlatformCompatibilityTests {
    static func main() {
        _ = NSApplication.shared
        let item = NSMenuItem(title: "Action", action: nil, keyEquivalent: "")
        AppKitCompatibility.setDoubleTapShortcutBadge("⇧⇧", on: item)
        if #available(macOS 14.0, *) {
            precondition(item.badge != nil && item.title == "Action")
        } else {
            precondition(item.title == "Action  ⇧⇧")
        }
        precondition(item.keyEquivalent.isEmpty)

        // 验证时钟的启停与所有权，不依赖可见窗口或显示器刷新事件。
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: window.contentLayoutRect)
        window.contentView = view
        var driver: OverlayRefreshDriver? = OverlayRefreshDriver()
        weak var weakDriver = driver
        var ticks = 0
        precondition(driver?.isRunning == false)
        driver?.start(in: view, framesPerSecond: 60) { ticks += 1 }
        precondition(driver?.isRunning == true)
        driver?.start(in: view, framesPerSecond: 60) { preconditionFailure("Duplicate start") }
        if #unavailable(macOS 14.0) {
            // Timer 不依赖屏幕刷新，Ventura 下可直接验证回调与停止。
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
            precondition(ticks > 0)
        }
        driver?.stop()
        driver?.stop()
        precondition(driver?.isRunning == false)
        if #unavailable(macOS 14.0) {
            let stoppedAt = ticks
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            precondition(ticks == stoppedAt)
        }
        driver?.start(in: view, framesPerSecond: 60) {}
        precondition(driver?.isRunning == true)
        driver?.stop()
        driver = nil
        precondition(weakDriver == nil)
        window.close()
        print("✓ Platform compatibility: menu shortcut and refresh driver lifecycle")
    }
}
