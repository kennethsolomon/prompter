import Foundation

/// Stops that arrive before AVFoundation reports the take as started. A stopRecording() sent then
/// is a no-op, so the request is remembered and replayed when the start is reported.
/// `keep` is the user stopping a take (it is saved); `discard` is a countdown cancel that raced the
/// start (it is deleted). A discard is never downgraded to a keep.
struct TakeStopRequests: Equatable {
    enum Kind: Equatable { case keep, discard }

    private var requests: [URL: Kind] = [:]

    mutating func request(_ kind: Kind, for url: URL) {
        guard requests[url] != .discard else { return }
        requests[url] = kind
    }

    func requested(for url: URL) -> Kind? {
        requests[url]
    }

    /// Called when the take's file is finished: returns how to treat it and forgets the request.
    mutating func finish(_ url: URL) -> Kind? {
        requests.removeValue(forKey: url)
    }
}
