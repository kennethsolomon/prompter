import Foundation
import Testing
@testable import Prompter

struct TakeStopRequestsTests {
    private let take = URL(fileURLWithPath: "/tmp/Prompter-1.mov")
    private let other = URL(fileURLWithPath: "/tmp/Prompter-2.mov")

    @Test func noRequestMeansNormalTake() {
        var stops = TakeStopRequests()
        #expect(stops.requested(for: take) == nil)
        #expect(stops.finish(take) == nil)
    }

    @Test func earlyUserStopIsReplayedAndKeepsTheTake() {
        var stops = TakeStopRequests()
        stops.request(.keep, for: take)
        #expect(stops.requested(for: take) == .keep)
        #expect(stops.requested(for: other) == nil)
        #expect(stops.finish(take) == .keep)
        #expect(stops.requested(for: take) == nil)
    }

    @Test func discardIsNeverDowngradedToKeep() {
        var stops = TakeStopRequests()
        stops.request(.discard, for: take)
        stops.request(.keep, for: take)
        #expect(stops.finish(take) == .discard)
    }

    @Test func keepCanBecomeDiscard() {
        var stops = TakeStopRequests()
        stops.request(.keep, for: take)
        stops.request(.discard, for: take)
        #expect(stops.finish(take) == .discard)
    }
}
