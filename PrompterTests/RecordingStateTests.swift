import Foundation
import Testing
@testable import Prompter

struct RecordingStateTests {
    @Test func discardedTakeReturnsRecordingToIdle() {
        #expect(RecordingState.recording(startedAt: nil).afterDiscardedTake == .idle)
        #expect(RecordingState.recording(startedAt: Date()).afterDiscardedTake == .idle)
    }

    @Test func discardedTakeLeavesNewerStatesAlone() {
        for state: RecordingState in [.idle, .countdown(2), .saving, .rehearsing] {
            #expect(state.afterDiscardedTake == state)
        }
    }

    @Test func finishedSaveReturnsOnlySavingToIdle() {
        #expect(RecordingState.saving.afterSave == .idle)
        for state: RecordingState in [.idle, .countdown(3), .recording(startedAt: nil), .rehearsing] {
            #expect(state.afterSave == state)
        }
    }
}
