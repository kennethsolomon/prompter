import Foundation
import Testing
@testable import Prompter

struct ScriptStoreTests {
    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("prompter-tests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func emptyDirectoryHasNoScripts() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try ScriptStore(directory: dir)
        #expect(store.scripts.isEmpty)
    }

    @Test func crudPersistsAcrossReload() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var store = try ScriptStore(directory: dir)
        let first = try store.create(title: "Intro", body: "Hello there", now: Date(timeIntervalSince1970: 100))
        let second = try store.create(title: "", body: "Second take", now: Date(timeIntervalSince1970: 200))
        try store.update(id: first.id, title: "Intro v2", body: "Hello again", now: Date(timeIntervalSince1970: 300))

        var reloaded = try ScriptStore(directory: dir)
        #expect(reloaded.scripts.count == 2)
        #expect(reloaded.script(id: first.id)?.title == "Intro v2")
        #expect(reloaded.script(id: first.id)?.body == "Hello again")
        #expect(reloaded.sorted.map(\.id) == [first.id, second.id], "newest edit first")
        #expect(reloaded.scripts == store.scripts)

        try reloaded.delete(id: first.id)
        let afterDelete = try ScriptStore(directory: dir)
        #expect(afterDelete.scripts.map(\.id) == [second.id])
    }

    @Test func unchangedUpdateKeepsTimestamp() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var store = try ScriptStore(directory: dir)
        let script = try store.create(title: "A", body: "B", now: Date(timeIntervalSince1970: 10))
        try store.update(id: script.id, title: "A", body: "B", now: Date(timeIntervalSince1970: 99))
        #expect(store.script(id: script.id)?.updatedAt == Date(timeIntervalSince1970: 10))
    }

    @Test func missingIDThrowsNotFound() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var store = try ScriptStore(directory: dir)
        #expect(throws: ScriptStoreError.self) { try store.delete(id: UUID()) }
        #expect(throws: ScriptStoreError.self) { try store.update(id: UUID(), title: "x", body: "y") }
    }

    @Test func damagedFileIsMovedAsideAndStoreStartsEmpty() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(ScriptStore.fileName)
        try Data("{broken".utf8).write(to: file)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        var store = try ScriptStore(directory: dir, now: now)
        #expect(store.scripts.isEmpty)
        let kept = try #require(store.quarantinedFileURL)
        #expect(kept == ScriptStore.quarantineURL(in: dir, now: now))
        #expect(try Data(contentsOf: kept) == Data("{broken".utf8), "the damaged bytes are preserved")
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let script = try store.create(title: "After", body: "Recovery")
        let reloaded = try ScriptStore(directory: dir)
        #expect(reloaded.scripts.map(\.id) == [script.id])
        #expect(reloaded.quarantinedFileURL == nil)
    }

    @Test func failedMoveAsideThrowsWithBothPaths() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("{broken".utf8).write(to: dir.appendingPathComponent(ScriptStore.fileName))
        try Data("occupied".utf8).write(to: ScriptStore.quarantineURL(in: dir, now: now))
        do {
            _ = try ScriptStore(directory: dir, now: now)
            Issue.record("expected quarantineFailed")
        } catch {
            guard case let .quarantineFailed(path, destination, _) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(path.hasSuffix(ScriptStore.fileName))
            #expect(destination.hasSuffix("scripts.corrupt-1700000000000.json"))
        }
    }

    @Test func displayTitleFallsBackToFirstLine() {
        let now = Date()
        let untitled = Script(id: UUID(), title: "  ", body: "\n  First line here\nSecond", createdAt: now, updatedAt: now)
        #expect(untitled.displayTitle == "First line here")
        let empty = Script(id: UUID(), title: "", body: "", createdAt: now, updatedAt: now)
        #expect(empty.displayTitle == "Untitled script")
    }
}

struct TextImportTests {
    @Test func decodesUTF8() throws {
        #expect(try TextImport.decode(Data("Hello, café".utf8), fileName: "a.txt") == "Hello, café")
    }

    @Test func stripsUTF8BOMAndNormalizesLineEndings() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("one\r\ntwo\rthree".utf8)
        #expect(try TextImport.decode(data, fileName: "a.txt") == "one\ntwo\nthree")
    }

    @Test func decodesUTF16WithBOM() throws {
        let data = try #require("Kumusta, mundo".data(using: .utf16))
        #expect(try TextImport.decode(data, fileName: "a.txt") == "Kumusta, mundo")
    }

    @Test func fallsBackToWindows1252() throws {
        // "café “quoted”" in Windows-1252: é = 0xE9, curly quotes = 0x93 / 0x94. Invalid as UTF-8.
        let data = Data("caf".utf8) + Data([0xE9, 0x20, 0x93]) + Data("quoted".utf8) + Data([0x94])
        #expect(try TextImport.decode(data, fileName: "legacy.txt") == "café “quoted”")
    }

    @Test func rejectsEmptyFile() {
        #expect(throws: TextImportError.self) { try TextImport.decode(Data(), fileName: "empty.txt") }
    }

    @Test func rejectsBinary() {
        let data = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x1A])
        #expect(throws: TextImportError.self) { try TextImport.decode(data, fileName: "image.txt") }
    }

    @Test func readsFileFromDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prompter-import-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("From disk".utf8).write(to: url)
        #expect(try TextImport.readText(at: url) == "From disk")
        #expect(TextImport.title(forFileName: "My Script.txt") == "My Script")
    }

    @Test func missingFileIsReadError() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).txt")
        #expect(throws: TextImportError.self) { try TextImport.readText(at: url) }
    }
}
