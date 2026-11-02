import Foundation
import Testing
@testable import Prompter

struct OrphanedTakesTests {
    @Test func removesOnlyLeftoverTakes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prompter-orphans-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let take = OrphanedTakes.url(in: dir, now: Date(timeIntervalSince1970: 1_700_000_000))
        let keepers = ["Prompter-notes.txt", "Other-1.mov", "scripts.json"].map { dir.appendingPathComponent($0) }
        for url in [take] + keepers { try Data("x".utf8).write(to: url) }

        #expect(OrphanedTakes.removeAll(in: dir).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: take.path))
        for url in keepers { #expect(FileManager.default.fileExists(atPath: url.path)) }
    }

    @Test func unreadableDirectoryReportsPath() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
        let failures = OrphanedTakes.removeAll(in: dir)
        #expect(failures.map(\.path) == [dir.path])
    }
}
