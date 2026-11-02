import AVFoundation
import Observation
import UIKit

struct Banner: Identifiable, Equatable {
    enum Kind { case info, error }
    enum Action: Equatable { case retrySave(URL) }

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
}

@MainActor
@Observable
final class AppModel {
    let teleprompter = TeleprompterController()
    @ObservationIgnored let camera = CameraService()
    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private var scriptStore: ScriptStore?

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

    @ObservationIgnored private weak var previewLayer: AVCaptureVideoPreviewLayer?
    @ObservationIgnored private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var rotationObservation: NSKeyValueObservation?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var pinchStartZoom: Double = 1
    /// Takes the user stopped while the recording was still starting. They are stopped, deleted and
    /// never saved.
    @ObservationIgnored private var discardedTakes: Set<URL> = []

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
        for failure in OrphanedTakes.removeAll(in: FileManager.default.temporaryDirectory) {
            startupErrors.append(failure.localizedDescription)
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
            let capabilities = try await camera.configure(resolution: settings.resolution, frameRate: settings.frameRate, exposureLocked: exposureLocked, zoom: zoom)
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
        case .recording:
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
        let url = OrphanedTakes.url(in: FileManager.default.temporaryDirectory, now: Date())
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        do {
            try await camera.startRecording(to: url, rotationAngle: angle)
            // Stop was tapped while the recording was starting: recordButtonTapped cancelled this
            // task and already returned to idle.
            if Task.isCancelled {
                discardedTakes.insert(url)
                recordingState = .idle // the start event may have landed before this check
                teleprompter.pause()
                await camera.stopRecording()
                return
            }
            if !isRecording { recordingState = .recording(startedAt: nil) }
            teleprompter.start()
        } catch {
            recordingState = .idle
            show(error)
        }
    }

    private func recordingFinished(url: URL, error: CameraError?) {
        if discardedTakes.remove(url) != nil {
            recordingState = .idle
            discard(url)
            return
        }
        teleprompter.pause()
        if let error {
            if FileManager.default.fileExists(atPath: url.path) {
                banner = Banner(kind: .error, message: error.localizedDescription + " Part of the take may be recoverable.", action: .retrySave(url))
            } else {
                show(error)
            }
            recordingState = .idle
            return
        }
        save(url)
    }

    private func discard(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            banner = Banner(kind: .error, message: "A cancelled take could not be deleted from \(url.path). (\(error.localizedDescription))")
        }
    }

    func save(_ url: URL) {
        recordingState = .saving
        Task {
            do {
                let result = try await PhotoLibrarySaver.save(videoAt: url)
                let where_ = result.addedToAlbum ? "the \(PhotoLibrarySaver.albumName) album" : "Photos (Recents)"
                let message = ["Saved to \(where_).", result.albumNote].compactMap { $0 }.joined(separator: " ")
                banner = Banner(kind: .info, message: message)
            } catch let error as PhotoSaveError {
                if case .cleanupFailed = error {
                    banner = Banner(kind: .error, message: error.localizedDescription)
                } else {
                    banner = Banner(kind: .error, message: error.localizedDescription, action: .retrySave(url))
                }
            }
            recordingState = .idle
        }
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
            if discardedTakes.contains(url) {
                // Started after the user already cancelled it.
                Task { await camera.stopRecording() }
            } else {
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
        case let .audioRouteChanged(name):
            audioInputName = name
        }
    }

    func show(_ error: any LocalizedError) {
        banner = Banner(kind: .error, message: error.errorDescription ?? String(describing: error))
    }
}
