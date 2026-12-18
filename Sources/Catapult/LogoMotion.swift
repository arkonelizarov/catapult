import AppKit

/// Moves the logo: files fly through the hoop one after another while they are sent, and the hoop gives way to
/// each of them. When the sending ends, the last file settles in the hoop. It only runs while something moves.
@MainActor final class LogoMotion {
    var onChange: (Logo.Pose) -> Void = { _ in }
    private var isReady = false, isMoving = false
    private var way = -1.0     // of one file: -1 out of sight, 0 in the hoop, 1 gone
    private var give = 0.0     // how much the hoop gives way: 0 at rest, 1 while files fly
    private var timer: Timer?
    private var last = 0.0

    func move(ready: Bool, moving: Bool) {
        isReady = ready
        isMoving = moving
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stop()
        } else if timer == nil, !isAtRest {
            last = CACurrentMediaTime()
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
                guard self != nil else { return timer.invalidate() }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let now = CACurrentMediaTime()
                    self.step(min(now - self.last, 0.05))
                    self.last = now
                }
            }
            // Keeps moving while a menu is open.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    var isAtRest: Bool { !isMoving && give == 0 && way == (isReady ? 0 : -1) }

    /// Moves on by `elapsed` seconds. One file takes two seconds.
    func step(_ elapsed: Double) {
        give += ((isMoving ? 1 : 0) - give) * (1 - exp(-5 * elapsed))
        let isLanding = !isMoving && isReady && way <= 0
        way += (isLanding ? min(1, -5 * way) : 1) * elapsed
        if isLanding, way > -0.004, give < 0.01 { return stop() }
        if way >= 1 {
            way = -1
            if !isMoving, !isReady { return stop() }
        }
        onChange(pose)
    }

    private var pose: Logo.Pose {
        let file = Logo.Pose.away * (0.4 * way + 0.6 * way * way * way)
        let inside = abs(file) < 80 ? (1 + cos(.pi * file / 80)) / 2 : 0
        return Logo.Pose(file: file, hoop: 1 + 0.45 * inside * give)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        way = isReady ? 0 : -1
        give = 0
        // Without motion, a file halfway out still tells that something is being sent.
        onChange(isMoving ? .moving : pose)
    }
}
