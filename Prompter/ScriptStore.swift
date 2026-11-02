import Foundation

struct Script: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var title: String
    var body: String
    let createdAt: Date
    var updatedAt: Date

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let firstLine = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let line = firstLine.trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "Untitled script" : String(line.prefix(60))
    }
}

enum ScriptStoreError: LocalizedError {
    case readFailed(path: String, underlying: String)
    case writeFailed(path: String, underlying: String)
    case quarantineFailed(path: String, destination: String, underlying: String)
    case notFound(id: UUID)

    var errorDescription: String? {
        switch self {
        case let .readFailed(path, underlying): "Scripts could not be read from \(path). (\(underlying))"
        case let .writeFailed(path, underlying): "Scripts could not be saved to \(path). (\(underlying))"
        case let .quarantineFailed(path, destination, underlying): "Saved scripts at \(path) are damaged and could not be moved aside to \(destination). (\(underlying))"
        case let .notFound(id): "Script \(id.uuidString) no longer exists."
        }
    }
}

/// Scripts as one JSON file. Every mutation writes atomically. The directory is injected so tests
/// use a temporary folder.
struct ScriptStore {
    static let fileName = "scripts.json"

    let fileURL: URL
    private(set) var scripts: [Script] = []
    /// Set when scripts.json could not be decoded: the damaged file was moved here and the store
    /// started empty.
    private(set) var quarantinedFileURL: URL?

    /// Newest edit first.
    var sorted: [Script] { scripts.sorted { $0.updatedAt > $1.updatedAt } }

    static func defaultDirectory() throws(ScriptStoreError) -> URL {
        do {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            return base.appendingPathComponent("Prompter", isDirectory: true)
        } catch {
            throw .readFailed(path: "Application Support", underlying: String(describing: error))
        }
    }

    init(directory: URL, now: Date = Date()) throws(ScriptStoreError) {
        fileURL = directory.appendingPathComponent(Self.fileName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .writeFailed(path: directory.path, underlying: String(describing: error))
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw .readFailed(path: fileURL.path, underlying: String(describing: error))
        }
        do {
            scripts = try Self.decoder.decode([Script].self, from: data)
        } catch {
            quarantinedFileURL = try Self.quarantine(fileURL, in: directory, now: now)
        }
    }

    static func quarantineURL(in directory: URL, now: Date) -> URL {
        let millis = Int64((now.timeIntervalSince1970 * 1000).rounded())
        return directory.appendingPathComponent("scripts.corrupt-\(millis).json")
    }

    private static func quarantine(_ file: URL, in directory: URL, now: Date) throws(ScriptStoreError) -> URL {
        let destination = quarantineURL(in: directory, now: now)
        do {
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            throw .quarantineFailed(path: file.path, destination: destination.path, underlying: String(describing: error))
        }
        return destination
    }

    func script(id: UUID) -> Script? {
        scripts.first { $0.id == id }
    }

    @discardableResult
    mutating func create(title: String, body: String, now: Date = Date()) throws(ScriptStoreError) -> Script {
        let script = Script(id: UUID(), title: title, body: body, createdAt: now, updatedAt: now)
        scripts.append(script)
        try persist()
        return script
    }

    mutating func update(id: UUID, title: String, body: String, now: Date = Date()) throws(ScriptStoreError) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { throw .notFound(id: id) }
        guard scripts[index].title != title || scripts[index].body != body else { return }
        scripts[index].title = title
        scripts[index].body = body
        scripts[index].updatedAt = now
        try persist()
    }

    mutating func delete(id: UUID) throws(ScriptStoreError) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { throw .notFound(id: id) }
        scripts.remove(at: index)
        try persist()
    }

    private func persist() throws(ScriptStoreError) {
        do {
            let data = try Self.encoder.encode(scripts)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            throw .writeFailed(path: fileURL.path, underlying: String(describing: error))
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder = JSONDecoder()
}
