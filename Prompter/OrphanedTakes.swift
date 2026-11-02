import Foundation

struct OrphanedTakeError: LocalizedError, Equatable {
    let path: String
    let underlying: String

    var errorDescription: String? { "A leftover take could not be cleaned up at \(path). (\(underlying))" }
}

/// Takes are recorded to `Prompter-<timestamp>.mov` in the temp directory. Any that are still there at
/// launch belong to a previous run whose save failed or never finished.
enum OrphanedTakes {
    static let prefix = "Prompter-"
    static let pathExtension = "mov"

    static func url(in directory: URL, now: Date) -> URL {
        directory.appendingPathComponent("\(prefix)\(Int(now.timeIntervalSince1970))").appendingPathExtension(pathExtension)
    }

    /// Deletes every leftover take in `directory`. Returns one error per file (or for the listing)
    /// that failed; the rest are still removed.
    static func removeAll(in directory: URL) -> [OrphanedTakeError] {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            return [OrphanedTakeError(path: directory.path, underlying: String(describing: error))]
        }
        var failures: [OrphanedTakeError] = []
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) && entry.pathExtension == pathExtension {
            do {
                try FileManager.default.removeItem(at: entry)
            } catch {
                failures.append(OrphanedTakeError(path: entry.path, underlying: String(describing: error)))
            }
        }
        return failures
    }
}
