import QuartzCore
import Observation

/// Drives ScrollEngine from a CADisplayLink using each frame's real time delta, so the speed is in
/// points per second regardless of refresh rate (60 or 120 Hz). Kept separate from AppModel so only
/// the scrolling text re-renders every frame.
@MainActor
@Observable
final class TeleprompterController {
    private(set) var engine = ScrollEngine()
    var speed: Double = 40
    private(set) var isScrubbing = false

    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval?
    @ObservationIgnored private var scrubWasRunning = false

    var offset: Double { engine.offset }
    var isRunning: Bool { engine.isRunning }

    func setContentHeight(_ height: Double) {
        engine.setContentHeight(height)
    }

    func start() {
        engine.start()
        if engine.isRunning { startDisplayLink() }
    }

    func pause() {
        engine.pause()
        stopDisplayLink()
    }

    func toggle() {
        if engine.isRunning { pause() } else { start() }
    }

    func backToStart() {
        engine.reset()
    }

    func beginScrub() {
        guard !isScrubbing else { return }
        isScrubbing = true
        scrubWasRunning = engine.isRunning
        engine.pause()
    }

    func scrub(by delta: Double) {
        engine.scrub(by: delta)
    }

    func endScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        if scrubWasRunning { start() }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkTarget(owner: self), selector: #selector(DisplayLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }

    fileprivate func tick(targetTimestamp: CFTimeInterval) {
        defer { lastTimestamp = targetTimestamp }
        guard let last = lastTimestamp else { return }
        engine.advance(by: targetTimestamp - last, speed: speed)
        if !engine.isRunning { stopDisplayLink() }
    }
}

/// CADisplayLink retains its target. This proxy holds the controller weakly so it can be released.
@MainActor
private final class DisplayLinkTarget: NSObject {
    weak var owner: TeleprompterController?

    init(owner: TeleprompterController) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.tick(targetTimestamp: link.targetTimestamp)
    }
}
