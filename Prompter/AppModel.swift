import AVFoundation
import Observation
import UIKit

struct Banner: Identifiable, Equatable {
    enum Kind { case info, error }
    enum Action: Equatable { case savePendingTakes }

    let id = UUID()
    let kind: Kind
    let message: String
    var action: Action?
}

enum CameraState: Equatable {
    case starting
    case ready(CameraCapabilities)
    case unavailable(CameraError)
}

enum RecordingState: Equatable {
    case idle
    case countdown(Int)
    case recording(startedAt: Date?)
    case saving
    /// Simulator / no camera: countdown then scroll, nothing recorded.
    case rehearsing

    /// State after a discarded take ends. Only a take that is still shown as recording returns to
    /// idle; a countdown or save that began since then is left alone.
    var afterDiscardedTake: RecordingState {
        if case .recording = self { return .idle }
        return self
    }

    /// State after a save finishes. Only the save itself returns to idle.
    var afterSave: RecordingState {
        self == .saving ? .idle : self
    }
}

@MainActor
@Observable
final class AppModel {
    let teleprompter = TeleprompterController()
    @ObservationIgnored let camera = CameraService()
    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private var scriptStore: ScriptStore?
    @ObservationIgnored private let pendingStore: Result<PendingTakes, PendingTakeError>

    var settings: AppSettings {
        didSet { settingsChanged(from: oldValue) }
    }
    private(set) var scripts: [Script] = []
    private(set) var cameraState: CameraState = .starting
    private(set) var recordingState: RecordingState = .idle
    private(set) var audioInputName = "Microphone"
    private(set) var interruption: String?
    private(set) var zoom: Double = 1
    var exposureLocked = false {
        didSet { applyExposureLock() }
    }
    var banner: Banner?
    var showAdjustments = false
    /// Takes on disk that are not in Photos yet. Re-read from PendingTakes after every change, so a
    /// replaced or dismissed banner never loses one.
    private(set) var pendingTakes: [URL] = []
    var showPendingTakesPrompt = false

    @ObservationIgnored private weak var previewLayer: AVCaptureVideoPreviewLayer?
    @ObservationIgnored private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var rotationObservation: NSKeyValueObservation?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var pinchStartZoom: Double = 1
    /// Stops requested before the take was reported as started, replayed when it starts.
    @ObservationIgnored private var stopRequests = TakeStopRequests()
    /// The take being recorded; kept out of `pendingTakes` until it finishes.
    @ObservationIgnored private var currentTakeURL: URL?
    @ObservationIgnored private var videoOnlyNoticeShown = false
    /// Latest audio availability reported by the camera, kept even before it is `.ready` so the
    /// mic chip is right from the start.
    @ObservationIgnored private var latestHasAudio: Bool?

    init(settingsStore: SettingsStore = SettingsStore()) {
        self.settingsStore = settingsStore
        var loaded = AppSettings()
        var startupErrors: [String] = []
        do {
            loaded = try settingsStore.load()
        } catch {
            startupErrors.append(error.localizedDescription)
        }
        settings = loaded
        teleprompter.speed = loaded.scrollSpeed
        do {
            let store = try ScriptStore(directory: ScriptStore.defaultDirectory())
            scriptStore = store
            scripts = store.sorted
            if let kept = store.quarantinedFileURL {
                startupErrors.append("Saved scripts were damaged, so Prompter started with an empty list. The damaged file was kept at \(kept.path).")
            }
        } catch {
            startupErrors.append(error.localizedDescription)
        }
        pendingStore = Result { () throws(PendingTakeError) in try PendingTakes(directory: PendingTakes.defaultDirectory()) }
        switch pendingStore {
        case let .success(store):
            do {
                if let kept = try store.quarantineDamagedSavedRecord(now: Date()) {
                    startupErrors.append("The list of takes already saved to Photos was damaged, so it was reset. A take saved just before may be offered again. The damaged file was kept at \(kept.url.path). (\(kept.reason))")
                }
            } catch {
                startupErrors.append(error.localizedDescription)
            }
            // Earlier builds recorded to tmp, which iOS may purge: adopt anything still there.
            for failure in store.add(takesFrom: FileManager.default.temporaryDirectory) + store.purgeSaved() {
                startupErrors.append(failure.localizedDescription)
            }
            do {
                pendingTakes = try store.list()
            } catch {
                startupErrors.append(error.localizedDescription)
            }
            showPendingTakesPrompt = !pendingTakes.isEmpty
        case let .failure(error):
            startupErrors.append(error.localizedDescription)
        }
        if !startupErrors.isEmpty {
            banner = Banner(kind: .error, message: startupErrors.joined(separator: "\n"))
        }
    }

    var selectedScript: Script? {
        settings.selectedScriptID.flatMap { id in scripts.first { $0.id == id } } ?? scripts.first
    }

    var isRecording: Bool {
        if case .recording = recordingState { return true }
        return false
    }

    var capabilities: CameraCapabilities? {
        if case let .ready(capabilities) = cameraState { return capabilities }
        return nil
    }

    // MARK: Lifecycle

    func start() async {
        UIApplication.shared.isIdleTimerDisabled = true
        audioInputName = CameraService.currentInputName()
        Task { [weak self, camera] in
            for await event in camera.events {
                self?.handle(event)
            }
        }
        do {
            var capabilities = try await camera.configure(resolution: settings.resolution, frameRate: settings.frameRate, exposureLocked: exposureLocked, zoom: zoom)
            if let latestHasAudio { capabilities.hasAudio = latestHasAudio }
            cameraState = .ready(capabilities)
            adoptActiveFormat(capabilities)
            audioInputName = CameraService.currentInputName()
            applyPreviewConnection()
        } catch {
            cameraState = .unavailable(error)
            if error != .unavailableInSimulator {
                show(error)
            }
        }
    }

    /// Called by the preview view once its layer exists. Rotation is tracked with
    /// AVCaptureDevice.RotationCoordinator, which reports the angle that keeps the horizon level for
    /// both the preview and the recorded file.
    func attach(previewLayer layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        guard rotationCoordinator == nil,
              let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] _, change in
            guard let angle = change.newValue else { return }
            Task { @MainActor in self?.applyPreviewRotation(angle) }
        }
    }

    // MARK: Recording

    func recordButtonTapped() {
        switch recordingState {
        case .idle:
            beginCountdown()
        case .countdown, .rehearsing:
            countdownTask?.cancel()
            teleprompter.pause()
            recordingState = .idle
        case let .recording(startedAt):
            if startedAt == nil, let url = currentTakeURL {
                // Not reported as started yet, so this stop may be a no-op: replay it on start.
                stopRequests.request(.keep, for: url)
            }
            Task { await camera.stopRecording() }
        case .saving:
            break
        }
    }

    private func beginCountdown() {
        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            for remaining in stride(from: 3, through: 1, by: -1) {
                self?.recordingState = .countdown(remaining)
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return // cancelled by the user
                }
            }
            await self?.countdownFinished()
        }
    }

    private func countdownFinished() async {
        guard capabilities != nil else {
            recordingState = .rehearsing
            teleprompter.start()
            return
        }
        let url: URL
        do {
            url = try pendingStore.get().newTakeURL(now: Date())
        } catch {
            recordingState = .idle
            show(error)
            return
        }
        currentTakeURL = url
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        do {
            try await camera.startRecording(to: url, rotationAngle: angle)
            // Stop was tapped while the recording was starting: recordButtonTapped cancelled this
            // task and already returned to idle.
            if Task.isCancelled {
                stopRequests.request(.discard, for: url)
                recordingState = recordingState.afterDiscardedTake // the start event may have landed before this check
                teleprompter.pause()
                await camera.stopRecording()
                return
            }
            if !isRecording { recordingState = .recording(startedAt: nil) }
            teleprompter.start()
        } catch {
            currentTakeURL = nil
            recordingState = .idle
            show(error)
        }
    }

    private func recordingFinished(url: URL, error: CameraError?) {
        if currentTakeURL == url { currentTakeURL = nil }
        if stopRequests.finish(url) == .discard {
            recordingState = recordingState.afterDiscardedTake
            discard(url)
            return
        }
        teleprompter.pause()
        if let error {
            refreshPendingTakes()
            if pendingTakes.contains(url) {
                banner = Banner(kind: .error, message: error.localizedDescription + " Part of the take may be recoverable, so it is kept with your unsaved takes.", action: .savePendingTakes)
            } else {
                show(error)
            }
            recordingState = .idle
            return
        }
        saveTakes([url])
    }

    private func discard(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do throws(PendingTakeError) {
            try pendingStore.get().remove(url)
        } catch {
            show(error)
        }
    }

    // MARK: Pending takes

    /// Clears the banner only when the save really starts; otherwise says why it did not.
    func saveAllPendingTakes() {
        guard recordingState == .idle else {
            let message = recordingState == .saving ? "Already saving your takes." : "Finish the current take first, then save your unsaved takes."
            banner = Banner(kind: .info, message: message, action: recordingState == .saving ? nil : .savePendingTakes)
            return
        }
        banner = nil
        refreshPendingTakes()
        saveTakes(pendingTakes)
    }

    func discardAllPendingTakes() {
        guard recordingState == .idle else { return }
        let count = pendingTakes.count
        let failures: [PendingTakeError]
        switch pendingStore {
        case let .success(store): failures = store.discardAll()
        case let .failure(error): failures = [error]
        }
        refreshPendingTakes()
        if failures.isEmpty {
            banner = Banner(kind: .info, message: count == 1 ? "Discarded 1 take." : "Discarded \(count) takes.")
        } else {
            banner = Banner(kind: .error, message: failures.map(\.localizedDescription).joined(separator: "\n"))
        }
    }

    private func refreshPendingTakes() {
        do throws(PendingTakeError) {
            pendingTakes = try pendingStore.get().list().filter { $0 != currentTakeURL }
        } catch {
            show(error)
        }
    }

    /// Saves each take to Photos and deletes it from PendingTakes only after its save succeeded.
    /// Runs as a background task so leaving the app does not cut a save short; if iOS ends the
    /// background time first, the remaining takes stay pending for the next launch.
    private func saveTakes(_ urls: [URL]) {
        guard !urls.isEmpty else {
            recordingState = .idle
            return
        }
        let store: PendingTakes
        do {
            store = try pendingStore.get()
        } catch {
            recordingState = .idle
            show(error)
            return
        }
        recordingState = .saving
        let backgroundTime = BackgroundTime(name: "Save takes to Photos")
        Task {
            var results: [PhotoSaveResult] = []
            var failures: [String] = []
            takes: for url in urls {
                do throws(PhotoSaveError) {
                    results.append(try await PhotoLibrarySaver.save(videoAt: url))
                } catch {
                    failures.append(error.localizedDescription)
                    if case .accessDenied = error { break takes }
                    continue takes
                }
                do throws(PendingTakeError) {
                    try store.removeSaved(url)
                } catch {
                    failures.append("Saved to Photos, but: \(error.localizedDescription)")
                }
            }
            refreshPendingTakes()
            banner = Self.saveBanner(results: results, failures: failures, attempted: urls.count, stillPending: !pendingTakes.isEmpty)
            recordingState = recordingState.afterSave
            backgroundTime.end()
        }
    }

    private static func saveBanner(results: [PhotoSaveResult], failures: [String], attempted: Int, stillPending: Bool) -> Banner {
        if failures.isEmpty {
            let where_ = results.allSatisfy(\.addedToAlbum) ? "the \(PhotoLibrarySaver.albumName) album" : "Photos (Recents)"
            let saved = results.count == 1 ? "Saved to \(where_)." : "Saved \(results.count) takes to \(where_)."
            return Banner(kind: .info, message: [saved, results.compactMap(\.albumNote).first].compactMap { $0 }.joined(separator: " "))
        }
        var parts: [String] = []
        if !results.isEmpty { parts.append("Saved \(results.count) of \(attempted) takes.") }
        parts += failures
        if stillPending { parts.append("Unsaved takes are kept; retry any time.") }
        return Banner(kind: .error, message: parts.joined(separator: " "), action: stillPending ? .savePendingTakes : nil)
    }

    // MARK: Camera controls

    func focus(atDevicePoint point: CGPoint) {
        let locked = exposureLocked
        Task {
            do throws(CameraError) {
                try await camera.focusAndExpose(at: point, exposureLocked: locked)
            } catch {
                show(error)
            }
        }
    }

    func pinchBegan() {
        pinchStartZoom = zoom
    }

    func pinchChanged(scale: Double) {
        guard let capabilities else { return }
        let target = ZoomMath.zoom(startingAt: pinchStartZoom, pinchScale: scale, min: capabilities.minZoom, max: capabilities.maxZoom)
        zoom = target
        Task {
            do throws(CameraError) {
                try await camera.setZoom(target)
            } catch {
                show(error)
            }
        }
    }

    private func applyExposureLock() {
        let locked = exposureLocked
        Task {
            do throws(CameraError) {
                try await camera.setExposureLocked(locked)
            } catch {
                show(error)
                // Keep the toggle honest. Reverting to unlocked cannot loop: a failed unlock is not reverted.
                if locked, exposureLocked { exposureLocked = false }
            }
        }
    }

    private func applyPreviewRotation(_ angle: CGFloat) {
        guard let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    /// Mirroring is a preview-only choice. The movie connection is never mirrored, so the file shows
    /// the true (unflipped) view.
    private func applyPreviewConnection() {
        guard let connection = previewLayer?.connection else { return }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = settings.mirrorPreview
        }
        if let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview {
            applyPreviewRotation(angle)
        }
    }

    // MARK: Settings

    private func settingsChanged(from old: AppSettings) {
        guard settings != old else { return }
        teleprompter.speed = settings.scrollSpeed
        do {
            try settingsStore.save(settings)
        } catch {
            show(error)
        }
        if settings.mirrorPreview != old.mirrorPreview { applyPreviewConnection() }
        if settings.resolution != old.resolution || settings.frameRate != old.frameRate {
            applyFormat()
        }
    }

    private func applyFormat() {
        guard capabilities != nil else { return }
        let resolution = settings.resolution
        let frameRate = settings.frameRate
        let locked = exposureLocked
        let zoom = zoom
        Task {
            do throws(CameraError) {
                let capabilities = try await camera.applyFormat(resolution: resolution, frameRate: frameRate, exposureLocked: locked, zoom: zoom)
                cameraState = .ready(capabilities)
                adoptActiveFormat(capabilities)
            } catch {
                show(error)
            }
        }
    }

    /// If the camera fell back (e.g. 60 fps not offered at 4K), the settings show what is really active.
    private func adoptActiveFormat(_ capabilities: CameraCapabilities) {
        zoom = capabilities.zoom
        if exposureLocked, !capabilities.exposureLocked {
            exposureLocked = false
            show(CameraError.exposureModeUnsupported(mode: "locked"))
        }
        if settings.resolution != capabilities.activeResolution || settings.frameRate != capabilities.activeFrameRate {
            settings.resolution = capabilities.activeResolution
            settings.frameRate = capabilities.activeFrameRate
        }
    }

    // MARK: Scripts

    func selectScript(_ id: UUID) {
        settings.selectedScriptID = id
        teleprompter.backToStart()
    }

    @discardableResult
    func createScript(title: String, body: String) -> Script? {
        mutateScripts { (store: inout ScriptStore) throws(ScriptStoreError) in try store.create(title: title, body: body) }
    }

    func updateScript(id: UUID, title: String, body: String) {
        mutateScripts { (store: inout ScriptStore) throws(ScriptStoreError) in try store.update(id: id, title: title, body: body) }
    }

    func deleteScript(id: UUID) {
        mutateScripts { (store: inout ScriptStore) throws(ScriptStoreError) in try store.delete(id: id) }
        if settings.selectedScriptID == id { settings.selectedScriptID = nil }
    }

    func importText(from url: URL) {
        do {
            let text = try TextImport.readText(at: url)
            if let script = createScript(title: TextImport.title(forFileName: url.lastPathComponent), body: text) {
                selectScript(script.id)
            }
        } catch {
            show(error)
        }
    }

    private func mutateScripts<Result>(_ change: (inout ScriptStore) throws(ScriptStoreError) -> Result) -> Result? {
        guard var store = scriptStore else {
            banner = Banner(kind: .error, message: "Scripts storage is unavailable, so changes cannot be saved.")
            return nil
        }
        do {
            let result = try change(&store)
            scriptStore = store
            scripts = store.sorted
            return result
        } catch {
            show(error)
            return nil
        }
    }

    // MARK: Events

    private func handle(_ event: CaptureEvent) {
        switch event {
        case let .recordingStarted(url):
            switch stopRequests.requested(for: url) {
            case .discard:
                // Started after the user already cancelled the countdown.
                Task { await camera.stopRecording() }
            case .keep:
                // Started after the user already tapped stop: end it and save what was recorded.
                recordingState = .recording(startedAt: Date())
                Task { await camera.stopRecording() }
            case nil:
                recordingState = .recording(startedAt: Date())
            }
        case let .recordingFinished(url, error):
            recordingFinished(url: url, error: error)
        case let .interrupted(reason):
            interruption = reason
        case .interruptionEnded, .sessionRestarted:
            interruption = nil
        case let .runtimeError(error):
            show(error)
        case let .videoOnly(reason):
            // Once per launch; the mic chip keeps showing the state after that.
            guard !videoOnlyNoticeShown else { return }
            videoOnlyNoticeShown = true
            show(reason)
        case let .audioRouteChanged(name):
            audioInputName = name
        case let .audioAvailabilityChanged(hasAudio):
            latestHasAudio = hasAudio
            if case var .ready(capabilities) = cameraState {
                capabilities.hasAudio = hasAudio
                cameraState = .ready(capabilities)
            }
        }
    }

    func show(_ error: any LocalizedError) {
        banner = Banner(kind: .error, message: error.errorDescription ?? String(describing: error))
    }
}

/// One background task per save. Ended exactly once: by the save finishing or by iOS expiring it,
/// whichever comes first.
@MainActor
private final class BackgroundTime {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
