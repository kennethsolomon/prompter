import Foundation

enum PendingTakeError: LocalizedError, Equatable {
    case directoryUnavailable(path: String, underlying: String)
    case listFailed(path: String, underlying: String)
    case moveFailed(from: String, to: String, underlying: String)
    case removeFailed(path: String, underlying: String)

    var errorDescription: String? {
        switch self {
        case let .directoryUnavailable(path, underlying):
            "The folder for unsaved takes at \(path) could not be created, so recording is off. (\(underlying))"
        case let .listFailed(path, underlying):
            "Unsaved takes in \(path) could not be listed. (\(underlying))"
        case let .moveFailed(from, to, underlying):
            "A leftover take at \(from) could not be moved to \(to). (\(underlying))"
        case let .removeFailed(path, underlying):
            "The take at \(path) could not be deleted. (\(underlying))"
        }
    }
}

/// Every take is recorded straight into this folder and stays there until it has been saved to
/// Photos or the user discards it. Application Support is not purged by iOS (tmp is), so a take
/// survives the app being killed mid-save or after a Photos permission change. The folder is
/// excluded from device backups because the files are large and short-lived.
struct PendingTakes {
    static let prefix = "Prompter-"
    static let pathExtension = "mov"

    let directory: URL

    static func defaultDirectory() throws(PendingTakeError) -> URL {
        do {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            return base.appendingPathComponent("PendingTakes", isDirectory: true)
        } catch {
            throw .directoryUnavailable(path: "Application Support", underlying: String(describing: error))
        }
    }

    init(directory: URL) throws(PendingTakeError) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = directory
            try url.setResourceValues(values)
        } catch {
            throw .directoryUnavailable(path: directory.path, underlying: String(describing: error))
        }
    }

    static func isTake(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix(prefix) && url.pathExtension == pathExtension
    }

    /// A fresh file URL for the next take. The UUID suffix keeps it unique next to kept takes.
    func newTakeURL(now: Date) -> URL {
        let suffix = UUID().uuidString.prefix(8)
        return directory.appendingPathComponent("\(Self.prefix)\(Int(now.timeIntervalSince1970))-\(suffix)").appendingPathExtension(Self.pathExtension)
    }

    /// Takes in the folder, oldest first (names start with the recording timestamp).
    func list() throws(PendingTakeError) -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter(Self.isTake)
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            throw .listFailed(path: directory.path, underlying: String(describing: error))
        }
    }

    /// Moves takes left in `source` (earlier builds recorded to tmp) into the store. Returns one
    /// error per file (or for the listing) that could not be moved; the rest are moved.
    func add(takesFrom source: URL) -> [PendingTakeError] {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        } catch {
            return [.listFailed(path: source.path, underlying: String(describing: error))]
        }
        var failures: [PendingTakeError] = []
        for entry in entries where Self.isTake(entry) {
            let destination = directory.appendingPathComponent(entry.lastPathComponent)
            do {
                try FileManager.default.moveItem(at: entry, to: destination)
            } catch {
                failures.append(.moveFailed(from: entry.path, to: destination.path, underlying: String(describing: error)))
            }
        }
        return failures
    }

    func remove(_ url: URL) throws(PendingTakeError) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw .removeFailed(path: url.path, underlying: String(describing: error))
        }
    }

    /// Deletes every take. Returns one error per take (or for the listing) that failed; the rest
    /// are still removed.
    func discardAll() -> [PendingTakeError] {
        let takes: [URL]
        do {
            takes = try list()
        } catch {
            return [error]
        }
        var failures: [PendingTakeError] = []
        for take in takes {
            do {
                try remove(take)
            } catch {
                failures.append(error)
            }
        }
        return failures
    }
}
