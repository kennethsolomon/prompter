import Foundation
import Testing
@testable import Prompter

struct ScrollEngineTests {
    private func runningEngine(height: Double = 1000) -> ScrollEngine {
        var engine = ScrollEngine()
        engine.setContentHeight(height)
        engine.start()
        return engine
    }

    @Test func advanceMovesBySpeedTimesDelta() {
        var engine = runningEngine()
        engine.advance(by: 0.05, speed: 40)
        #expect(abs(engine.offset - 2) < 1e-12)
    }

    @Test func slowSpeedsStayFractional() {
        var engine = runningEngine()
        for _ in 0..<120 { engine.advance(by: 1.0 / 120.0, speed: 5) }
        #expect(abs(engine.offset - 5) < 1e-9)
        var single = runningEngine()
        single.advance(by: 1.0 / 120.0, speed: 5)
        #expect(single.offset > 0.04 && single.offset < 0.042, "one 120 Hz frame at 5 pt/s is ~0.0417 pt, not rounded")
    }

    @Test func frameRateDoesNotChangeDistance() {
        var at60 = runningEngine()
        var at120 = runningEngine()
        for _ in 0..<60 { at60.advance(by: 1.0 / 60.0, speed: 50) }
        for _ in 0..<120 { at120.advance(by: 1.0 / 120.0, speed: 50) }
        #expect(abs(at60.offset - at120.offset) < 1e-9)
    }

    @Test func pausedEngineDoesNotMove() {
        var engine = runningEngine()
        engine.pause()
        engine.advance(by: 1, speed: 100)
        #expect(engine.offset == 0)
        #expect(!engine.isRunning)
    }

    @Test func notStartedEngineDoesNotMove() {
        var engine = ScrollEngine()
        engine.setContentHeight(500)
        engine.advance(by: 1, speed: 100)
        #expect(engine.offset == 0)
    }

    @Test func ignoresNonPositiveDeltaAndSpeed() {
        var engine = runningEngine()
        engine.advance(by: -1, speed: 100)
        engine.advance(by: 0, speed: 100)
        engine.advance(by: 1, speed: 0)
        engine.advance(by: 1, speed: -50)
        #expect(engine.offset == 0)
    }

    @Test func longFrameGapIsCapped() {
        var engine = runningEngine()
        engine.advance(by: 5, speed: 100)
        #expect(engine.offset == ScrollEngine.maxFrameDelta * 100)
    }

    @Test func clampsAtContentEndAndStops() {
        var engine = runningEngine(height: 30)
        for _ in 0..<20 { engine.advance(by: 0.1, speed: 100) }
        #expect(engine.offset == 30)
        #expect(engine.isAtEnd)
        #expect(!engine.isRunning)
    }

    @Test func startAtEndRewinds() {
        var engine = runningEngine(height: 10)
        engine.advance(by: 0.1, speed: 200)
        #expect(engine.isAtEnd)
        engine.start()
        #expect(engine.offset == 0)
        #expect(engine.isRunning)
    }

    @Test func scrubClampsBothWays() {
        var engine = runningEngine(height: 100)
        engine.scrub(by: 40)
        #expect(engine.offset == 40)
        engine.scrub(by: -500)
        #expect(engine.offset == 0)
        engine.scrub(by: 500)
        #expect(engine.offset == 100)
        engine.scrub(to: 25.5)
        #expect(engine.offset == 25.5)
    }

    @Test func shrinkingContentReclampsOffset() {
        var engine = runningEngine(height: 100)
        engine.scrub(to: 80)
        engine.setContentHeight(50)
        #expect(engine.offset == 50)
        engine.setContentHeight(-10)
        #expect(engine.contentHeight == 0)
        #expect(engine.offset == 0)
    }

    @Test func resetKeepsRunningState() {
        var engine = runningEngine()
        engine.advance(by: 0.1, speed: 100)
        engine.reset()
        #expect(engine.offset == 0)
        #expect(engine.isRunning)
    }

    @Test func toggleFlipsRunning() {
        var engine = ScrollEngine()
        engine.setContentHeight(100)
        engine.toggle()
        #expect(engine.isRunning)
        engine.toggle()
        #expect(!engine.isRunning)
    }

    @Test func emptyContentNeverRuns() {
        var engine = ScrollEngine()
        engine.start()
        #expect(!engine.isRunning, "nothing to scroll, so no display timer should be started")
        engine.toggle()
        #expect(!engine.isRunning)
    }

    @Test func contentShrinkingToZeroStopsOnNextFrame() {
        var engine = runningEngine(height: 300)
        engine.setContentHeight(0)
        engine.advance(by: 1.0 / 120.0, speed: 40)
        #expect(!engine.isRunning)
        #expect(engine.offset == 0)
    }
}
