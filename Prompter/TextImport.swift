import Foundation

enum TextImportError: LocalizedError {
    case accessDenied(file: String)
    case readFailed(file: String, underlying: String)
    case empty(file: String)
    case undecodable(file: String, byteCount: Int)

    var errorDescription: String? {
        switch self {
        case let .accessDenied(file): "Prompter was not given access to \"\(file)\"."
        case let .readFailed(file, underlying): "\"\(file)\" could not be read. (\(underlying))"
        case let .empty(file): "\"\(file)\" is empty."
        case let .undecodable(file, byteCount):
            "\"\(file)\" (\(byteCount) bytes) is not plain text in UTF-8, UTF-16, Windows-1252 or Mac Roman."
        }
    }
}

enum TextImport {
    /// Tried in order after UTF-8 / BOM-marked UTF-16 fail.
    static let fallbackEncodings: [String.Encoding] = [.windowsCP1252, .macOSRoman]

    /// Reads a file picked with .fileImporter. The URL is security scoped and must be opened and closed.
    static func readText(at url: URL) throws(TextImportError) -> String {
        let name = url.lastPathComponent
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw .accessDenied(file: name)
        } catch {
            throw .readFailed(file: name, underlying: String(describing: error))
        }
        return try decode(data, fileName: name)
    }

    /// UTF-8 first (BOM stripped), then UTF-16 when a BOM says so, then legacy 8-bit encodings.
    /// Data containing NUL bytes without a UTF-16 BOM is treated as binary and rejected.
    static func decode(_ data: Data, fileName: String) throws(TextImportError) -> String {
        guard !data.isEmpty else { throw .empty(file: fileName) }
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            guard let text = String(data: data, encoding: .utf16) else {
                throw .undecodable(file: fileName, byteCount: data.count)
            }
            return normalized(text)
        }
        guard !bytes.contains(0) else { throw .undecodable(file: fileName, byteCount: data.count) }
        let body = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(bytes.dropFirst(3)) : data
        if let text = String(data: body, encoding: .utf8) {
            return normalized(text)
        }
        for encoding in fallbackEncodings {
            if let text = String(data: body, encoding: encoding) {
                return normalized(text)
            }
        }
        throw .undecodable(file: fileName, byteCount: data.count)
    }

    /// Windows and classic Mac line endings become "\n".
    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    static func title(forFileName name: String) -> String {
        (name as NSString).deletingPathExtension
    }
}
