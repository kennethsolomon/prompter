import Foundation

/// Pure teleprompter scroll math. Offsets are in points and stay fractional so slow speeds glide
/// instead of stepping. The display link feeds real frame deltas into `advance(by:speed:)`.
struct ScrollEngine: Equatable, Sendable {
    /// A frame delta longer than this (app resumed, debugger pause) is treated as one normal frame,
    /// so the script never jumps ahead.
    static let maxFrameDelta: TimeInterval = 0.1

    private(set) var offset: Double = 0
    private(set) var isRunning = false
    private(set) var contentHeight: Double = 0

    var isAtEnd: Bool { contentHeight > 0 && offset >= contentHeight }
    var hasContent: Bool { contentHeight > 0 }

    mutating func setContentHeight(_ height: Double) {
        contentHeight = max(0, height)
        offset = clamped(offset)
    }

    /// Does nothing until there is content to scroll, so no display timer runs for an empty script.
    mutating func start() {
        guard hasContent else { return }
        if isAtEnd { offset = 0 }
        isRunning = true
    }

    mutating func pause() {
        isRunning = false
    }

    mutating func toggle() {
        if isRunning { pause() } else { start() }
    }

    /// Moves the script by `speed` points per second for `dt` seconds. Stops at the end.
    mutating func advance(by dt: TimeInterval, speed: Double) {
        guard isRunning, dt > 0, speed > 0 else { return }
        let step = min(dt, Self.maxFrameDelta) * speed
        offset = clamped(offset + step)
        if isAtEnd || !hasContent { isRunning = false }
    }

    /// Drag scrubbing. A positive delta moves the script forward (text moves up).
    mutating func scrub(by delta: Double) {
        offset = clamped(offset + delta)
    }

    mutating func scrub(to newOffset: Double) {
        offset = clamped(newOffset)
    }

    /// Back to start. Keeps the running state so a reset during a take carries on scrolling.
    mutating func reset() {
        offset = 0
    }

    private func clamped(_ value: Double) -> Double {
        min(max(0, value), contentHeight)
    }
}
