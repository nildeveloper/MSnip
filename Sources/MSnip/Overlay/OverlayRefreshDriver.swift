import AppKit
import QuartzCore

/// Overlay 的主线程刷新时钟。平台选择及生命周期与指针、磁吸算法分离。
@MainActor
final class OverlayRefreshDriver {
    private var target: TickTarget?
    private var onTick: (@MainActor () -> Void)?

    var isRunning: Bool { target != nil }

    func start(in view: NSView, framesPerSecond: Int, onTick: @escaping @MainActor () -> Void) {
        guard !isRunning else { return }
        let fps = max(1, framesPerSecond)
        let target = TickTarget(owner: self)
        self.target = target
        self.onTick = onTick

        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: target, selector: #selector(TickTarget.tick(_:)))
            let rate = Float(fps)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            target.invalidate = { [weak link] in link?.invalidate() }
            link.add(to: .main, forMode: .common)
        } else {
            let timer = Timer(timeInterval: 1.0 / Double(fps), target: target,
                              selector: #selector(TickTarget.tick(_:)), userInfo: nil, repeats: true)
            target.invalidate = { [weak timer] in timer?.invalidate() }
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func stop() {
        let active = target
        target = nil
        onTick = nil
        active?.stop()
    }

    /// RunLoop 强持有时钟及 target；弱引用 owner 避免意外延长 Overlay 的生命周期。
    @MainActor
    private final class TickTarget: NSObject {
        weak var owner: OverlayRefreshDriver?
        var invalidate: (() -> Void)?

        init(owner: OverlayRefreshDriver) {
            self.owner = owner
        }

        func stop() {
            let cancel = invalidate
            invalidate = nil
            cancel?()
        }

        @objc func tick(_ sender: Any) {
            guard let owner, owner.target === self else {
                stop()
                return
            }
            owner.onTick?()
        }
    }
}
