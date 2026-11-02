import Foundation

enum PendingTakeError: LocalizedError, Equatable {
    case directoryUnavailable(path: String, underlying: String)
    case listFailed(path: String, underlying: String)
    case moveFailed(from: String, to: String, underlying: String)
    case removeFailed(path: String, underlying: String)
    case savedRecordFailed(path: String, underlying: String)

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
        case let .savedRecordFailed(path, underlying):
            "The list of takes already saved to Photos at \(path) could not be read or written. (\(underlying))"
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
    /// Names of takes already saved to Photos whose file is not deleted yet. They are never offered
    /// for saving again, so a failed delete cannot duplicate a take in Photos.
    static let savedRecordName = "saved-awaiting-delete.json"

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

    private var savedRecordURL: URL {
        directory.appendingPathComponent(Self.savedRecordName)
    }

    /// Takes in the folder that still need saving, oldest first (names start with the recording
    /// timestamp). Takes already saved to Photos are left out.
    func list() throws(PendingTakeError) -> [URL] {
        let saved = try savedNames()
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            throw .listFailed(path: directory.path, underlying: String(describing: error))
        }
        return entries
            .filter { Self.isTake($0) && !saved.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Deletes a take that was just saved to Photos. It is recorded as saved first, so if the
    /// delete fails it is not offered again and `purgeSaved()` retries the delete later.
    func removeSaved(_ url: URL) throws(PendingTakeError) {
        var saved = try savedNames()
        saved.insert(url.lastPathComponent)
        try writeSavedNames(saved)
        try remove(url)
        saved.remove(url.lastPathComponent)
        try writeSavedNames(saved)
    }

    /// Retries deleting takes already saved to Photos. Returns one error per take (or for the
    /// record) that failed; those stay recorded and are retried next time.
    func purgeSaved() -> [PendingTakeError] {
        var saved: Set<String>
        do {
            saved = try savedNames()
        } catch {
            return [error]
        }
        guard !saved.isEmpty else { return [] }
        var failures: [PendingTakeError] = []
        for name in saved.sorted() {
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                do {
                    try remove(url)
                } catch {
                    failures.append(error)
                    continue
                }
            }
            saved.remove(name)
        }
        do {
            try writeSavedNames(saved)
        } catch {
            failures.append(error)
        }
        return failures
    }

    static func quarantineURL(in directory: URL, now: Date) -> URL {
        let millis = Int64((now.timeIntervalSince1970 * 1000).rounded())
        return directory.appendingPathComponent("saved-awaiting-delete.corrupt-\(millis).json")
    }

    struct QuarantinedRecord: Equatable {
        let url: URL
        let reason: String
    }

    /// Moves a saved record that cannot be decoded aside so it does not block saving or discarding
    /// takes, and returns where it was kept and why. Returns nil when the record is missing or readable.
    func quarantineDamagedSavedRecord(now: Date) throws(PendingTakeError) -> QuarantinedRecord? {
        guard FileManager.default.fileExists(atPath: savedRecordURL.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: savedRecordURL)
        } catch {
            throw .savedRecordFailed(path: savedRecordURL.path, underlying: String(describing: error))
        }
        let reason: String
        do {
            _ = try JSONDecoder().decode(Set<String>.self, from: data)
            return nil
        } catch {
            reason = String(describing: error)
        }
        let destination = Self.quarantineURL(in: directory, now: now)
        do {
            try FileManager.default.moveItem(at: savedRecordURL, to: destination)
        } catch {
            throw .moveFailed(from: savedRecordURL.path, to: destination.path, underlying: String(describing: error))
        }
        return QuarantinedRecord(url: destination, reason: reason)
    }

    private func savedNames() throws(PendingTakeError) -> Set<String> {
        guard FileManager.default.fileExists(atPath: savedRecordURL.path) else { return [] }
        do {
            return try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: savedRecordURL))
        } catch {
            throw .savedRecordFailed(path: savedRecordURL.path, underlying: String(describing: error))
        }
    }

    private func writeSavedNames(_ names: Set<String>) throws(PendingTakeError) {
        do {
            try JSONEncoder().encode(names.sorted()).write(to: savedRecordURL, options: .atomic)
        } catch {
            throw .savedRecordFailed(path: savedRecordURL.path, underlying: String(describing: error))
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

    /// Deletes every take, including saved ones awaiting delete. Returns one error per take (or
    /// for the listing) that failed; the rest are still removed.
    func discardAll() -> [PendingTakeError] {
        var failures = purgeSaved()
        let takes: [URL]
        do {
            takes = try list()
        } catch {
            return failures + [error]
        }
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
