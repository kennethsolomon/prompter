import Foundation
import Testing
@testable import Prompter

struct PendingTakesTests {
    private func makeStore() throws -> PendingTakes {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prompter-pending-\(UUID().uuidString)", isDirectory: true)
        return try PendingTakes(directory: dir)
    }

    private func write(_ url: URL) throws {
        try Data("x".utf8).write(to: url)
    }

    @Test func listReturnsOnlyTakesOldestFirst() throws {
        let store = try makeStore()
        defer { _ = store.discardAll() }
        let newer = store.newTakeURL(now: Date(timeIntervalSince1970: 1_700_000_100))
        let older = store.newTakeURL(now: Date(timeIntervalSince1970: 1_700_000_000))
        let others = ["Prompter-notes.txt", "Other-1.mov"].map { store.directory.appendingPathComponent($0) }
        for url in [newer, older] + others { try write(url) }

        #expect(try store.list() == [older, newer])
    }

    @Test func newTakeURLsAreUniqueWithinTheSameSecond() throws {
        let store = try makeStore()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(store.newTakeURL(now: now) != store.newTakeURL(now: now))
        #expect(PendingTakes.isTake(store.newTakeURL(now: now)))
    }

    @Test func addMovesLeftoverTakesFromAnotherFolder() throws {
        let store = try makeStore()
        defer { _ = store.discardAll() }
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("prompter-old-tmp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let take = source.appendingPathComponent("Prompter-1700000000.mov")
        let unrelated = source.appendingPathComponent("scripts.json")
        try write(take)
        try write(unrelated)

        #expect(store.add(takesFrom: source).isEmpty)
        #expect(try store.list().map(\.lastPathComponent) == ["Prompter-1700000000.mov"])
        #expect(!FileManager.default.fileExists(atPath: take.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test func addFromMissingFolderReportsPath() throws {
        let store = try makeStore()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
        #expect(store.add(takesFrom: missing).count == 1)
    }

    @Test func removeDeletesOneTake() throws {
        let store = try makeStore()
        defer { _ = store.discardAll() }
        let first = store.newTakeURL(now: Date(timeIntervalSince1970: 1))
        let second = store.newTakeURL(now: Date(timeIntervalSince1970: 2))
        try write(first)
        try write(second)

        try store.remove(first)
        #expect(try store.list() == [second])
        #expect(throws: PendingTakeError.self) { try store.remove(first) }
    }

    @Test func discardAllDeletesEveryTakeAndKeepsOtherFiles() throws {
        let store = try makeStore()
        let take = store.newTakeURL(now: Date(timeIntervalSince1970: 1))
        let other = store.directory.appendingPathComponent("keep.txt")
        try write(take)
        try write(other)
        defer { try? FileManager.default.removeItem(at: store.directory) }

        #expect(store.discardAll().isEmpty)
        #expect(try store.list().isEmpty)
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func discardAllOnMissingFolderReportsPath() throws {
        let store = try makeStore()
        try FileManager.default.removeItem(at: store.directory)
        let failures = store.discardAll()
        #expect(failures.count == 1)
        guard case let .listFailed(path, _) = failures.first else {
            Issue.record("expected listFailed, got \(failures)")
            return
        }
        #expect(path == store.directory.path)
    }

    @Test func removeSavedDeletesTheTakeAndLeavesNoRecord() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let take = store.newTakeURL(now: Date(timeIntervalSince1970: 1))
        try write(take)

        try store.removeSaved(take)
        #expect(!FileManager.default.fileExists(atPath: take.path))
        #expect(try store.list().isEmpty)
        #expect(store.purgeSaved().isEmpty)
    }

    @Test func savedTakeWhoseDeleteFailedIsHiddenThenPurged() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let saved = store.newTakeURL(now: Date(timeIntervalSince1970: 1))
        let unsaved = store.newTakeURL(now: Date(timeIntervalSince1970: 2))
        try write(unsaved)

        // No file yet, so the delete fails after the take is recorded as saved.
        #expect(throws: PendingTakeError.self) { try store.removeSaved(saved) }
        try write(saved)

        #expect(try store.list() == [unsaved])
        #expect(store.purgeSaved().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: saved.path))
        #expect(FileManager.default.fileExists(atPath: unsaved.path))

        // The record is cleared: a new file with that name is offered again.
        try write(saved)
        #expect(try store.list() == [saved, unsaved])
    }

    @Test func damagedSavedRecordIsMovedAsideSoListWorks() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let record = store.directory.appendingPathComponent(PendingTakes.savedRecordName)
        try Data("not json".utf8).write(to: record)
        let take = store.newTakeURL(now: Date(timeIntervalSince1970: 1))
        try write(take)
        let now = Date(timeIntervalSince1970: 1_700_000_000.123)

        let kept = try #require(try store.quarantineDamagedSavedRecord(now: now))
        #expect(kept.url == PendingTakes.quarantineURL(in: store.directory, now: now))
        #expect(kept.url.lastPathComponent == "saved-awaiting-delete.corrupt-1700000000123.json")
        #expect(kept.reason.contains("dataCorrupted"))
        #expect(FileManager.default.fileExists(atPath: kept.url.path))
        #expect(!FileManager.default.fileExists(atPath: record.path))
        #expect(try store.list() == [take])
        #expect(store.purgeSaved().isEmpty)
    }

    @Test func readableSavedRecordIsLeftInPlace() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let record = store.directory.appendingPathComponent(PendingTakes.savedRecordName)
        try Data(#"["Prompter-1-abc.mov"]"#.utf8).write(to: record)

        #expect(try store.quarantineDamagedSavedRecord(now: Date()) == nil)
        #expect(FileManager.default.fileExists(atPath: record.path))
    }
}
