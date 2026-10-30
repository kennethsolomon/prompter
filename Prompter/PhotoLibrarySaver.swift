import Photos

enum PhotoSaveError: LocalizedError {
    case accessDenied
    case saveFailed(file: String, underlying: String)
    case cleanupFailed(file: String, underlying: String)

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            "Prompter cannot add videos to Photos. Allow it in Settings > Privacy & Security > Photos > Prompter. The take is kept so you can retry the save."
        case let .saveFailed(file, underlying):
            "\(file) could not be saved to Photos. (\(underlying))"
        case let .cleanupFailed(file, underlying):
            "Saved to Photos, but the temporary file \(file) could not be removed. (\(underlying))"
        }
    }
}

struct PhotoSaveResult: Sendable {
    let addedToAlbum: Bool
    /// Why the album step was skipped, if it was.
    let albumNote: String?
}

/// Saving a video needs only add-only access. Creating or finding the "Prompter" album needs
/// read-write access (PhotoKit cannot fetch or create collections under add-only), so that is
/// requested separately and, when refused, the video still lands in Recents.
enum PhotoLibrarySaver {
    static let albumName = "Prompter"

    static func save(videoAt url: URL) async throws(PhotoSaveError) -> PhotoSaveResult {
        let addStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard addStatus == .authorized || addStatus == .limited else { throw .accessDenied }

        let readWrite = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        let canUseAlbum = readWrite == .authorized || readWrite == .limited
        let fileName = url.lastPathComponent

        var albumID: String?
        var note: String?
        if canUseAlbum {
            do {
                albumID = try await findOrCreateAlbumID()
            } catch {
                note = "The Prompter album could not be opened, so the take is in Recents (\(error.localizedDescription))."
            }
        } else {
            note = "Full Photos access was not given, so the take is in Recents, not the Prompter album."
        }

        let targetAlbumID = albumID
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: url, options: nil)
                guard let targetAlbumID,
                      let placeholder = request.placeholderForCreatedAsset,
                      let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [targetAlbumID], options: nil).firstObject,
                      let albumChange = PHAssetCollectionChangeRequest(for: album) else { return }
                albumChange.addAssets([placeholder] as NSArray)
            }
        } catch {
            throw .saveFailed(file: fileName, underlying: String(describing: error))
        }
        let addedToAlbum = albumID != nil

        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw .cleanupFailed(file: fileName, underlying: String(describing: error))
        }
        return PhotoSaveResult(addedToAlbum: addedToAlbum, albumNote: note)
    }

    private static let albumIDKey = "prompter.photos.albumID"

    /// Looks up the album by the identifier saved last time, then by title, else creates it.
    private static func findOrCreateAlbumID() async throws -> String {
        if let saved = UserDefaults.standard.string(forKey: albumIDKey),
           PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [saved], options: nil).firstObject != nil {
            return saved
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        if let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject {
            UserDefaults.standard.set(existing.localIdentifier, forKey: albumIDKey)
            return existing.localIdentifier
        }
        let holder = PlaceholderID()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            holder.value = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let created = holder.value else {
            throw PhotoSaveError.saveFailed(file: albumName, underlying: "album creation returned no identifier")
        }
        UserDefaults.standard.set(created, forKey: albumIDKey)
        return created
    }
}

/// Carries the new album's identifier out of the performChanges block, which runs once on a
/// Photos queue before the awaiting caller resumes.
private final class PlaceholderID: @unchecked Sendable {
    var value: String?
}
