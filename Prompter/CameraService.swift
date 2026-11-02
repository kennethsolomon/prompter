import AVFoundation

/// AVCaptureSession is thread safe for the calls the preview layer makes, but is not marked Sendable.
/// This wrapper lets the main-actor preview view receive it from the capture actor.
struct SessionHandle: @unchecked Sendable {
    let session: AVCaptureSession
}

struct CameraCapabilities: Equatable, Sendable {
    var resolutions: [VideoResolution]
    var frameRates: [FrameRate]
    var activeResolution: VideoResolution
    var activeFrameRate: FrameRate
    var minZoom: Double
    var maxZoom: Double
    var hasAudio: Bool
    /// Zoom actually applied after a format change, clamped to the new format's range.
    var zoom: Double
    var exposureLocked: Bool
}

enum CaptureEvent: Sendable {
    case recordingStarted(url: URL)
    case recordingFinished(url: URL, error: CameraError?)
    case interrupted(reason: String)
    case interruptionEnded
    case runtimeError(CameraError)
    case sessionRestarted
    case audioRouteChanged(inputName: String)
    case audioAvailabilityChanged(hasAudio: Bool)
    /// Takes will have no sound track, and why.
    case videoOnly(CameraError)
}

/// Owns the capture session. Every call runs on one serial queue (the actor's executor), so
/// session work never blocks the main thread.
actor CameraService {
    private let queue = DispatchSerialQueue(label: "com.kennethsolomon.prompter.capture")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated let sessionHandle = SessionHandle(session: AVCaptureSession())
    nonisolated let events: AsyncStream<CaptureEvent>
    private let eventContinuation: AsyncStream<CaptureEvent>.Continuation

    private var session: AVCaptureSession { sessionHandle.session }
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoDevice: AVCaptureDevice?
    private var audioInput: AVCaptureDeviceInput?
    /// Microphone access was granted, so a missing audio input is retried on route changes.
    private var wantsAudio = false
    private var formats: [AVCaptureDevice.Format] = []
    private var recordingDelegate: RecordingDelegate?
    private var observers: [NSObjectProtocol] = []
    private var signalTask: Task<Void, Never>?
    private var isConfigured = false
    private var lastInputPortUID: String?

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: CaptureEvent.self, bufferingPolicy: .unbounded)
        events = stream
        eventContinuation = continuation
    }

    var isRecording: Bool { movieOutput.isRecording }

    // MARK: Setup

    func configure(resolution: VideoResolution, frameRate: FrameRate, exposureLocked: Bool, zoom: Double) async throws(CameraError) -> CameraCapabilities {
        #if targetEnvironment(simulator)
        throw .unavailableInSimulator
        #else
        guard await Self.requestAccess(for: .video) else { throw .cameraAccessDenied }
        let micAllowed = await Self.requestAccess(for: .audio)
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) else {
            throw .noFrontCamera
        }
        var audioProblem: CameraError? = micAllowed ? nil : .microphoneAccessDenied
        if micAllowed {
            do {
                try configureAudioSession()
            } catch {
                audioProblem = error
            }
        }
        if let problem = try addInputsAndOutput(video: device, withAudio: micAllowed && audioProblem == nil) {
            audioProblem = problem
        }
        if let audioProblem {
            eventContinuation.yield(.videoOnly(Self.videoOnlyReason(audioProblem)))
        }

        wantsAudio = micAllowed
        videoDevice = device
        formats = device.formats
        configureMovieConnection()
        installObservers()
        lastInputPortUID = Self.currentInputPortUID()
        isConfigured = true

        let capabilities = try applyFormat(resolution: resolution, frameRate: frameRate, exposureLocked: exposureLocked, zoom: zoom)
        session.startRunning()
        return capabilities
        #endif
    }

    /// Switches resolution / frame rate. Refused while recording, because changing the active format
    /// mid-take ends the movie file. Changing the active format resets zoom and exposure, so the
    /// current zoom (clamped to the new range) and exposure lock are reapplied in the same lock.
    func applyFormat(resolution: VideoResolution, frameRate: FrameRate, exposureLocked: Bool, zoom: Double) throws(CameraError) -> CameraCapabilities {
        guard let device = videoDevice else { throw .notRunning }
        guard !movieOutput.isRecording else { throw .alreadyRecording }
        let infos = formats.map(Self.info(for:))
        let available = FormatSelection.availableResolutions(in: infos)
        let wantedResolution = available.contains(resolution) ? resolution : (available.last ?? resolution)
        guard let choice = FormatSelection.choose(resolution: wantedResolution, frameRate: frameRate, in: infos) else {
            throw .noFormat(resolution: resolution.rawValue, frameRate: frameRate.rawValue)
        }
        do {
            try device.lockForConfiguration()
        } catch {
            throw .configurationFailed(step: "locking the camera to set its format", underlying: String(describing: error))
        }
        let duration = CMTime(value: 1, timescale: CMTimeScale(choice.frameRate.rawValue))
        device.activeFormat = formats[choice.formatIndex]
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if exposureLocked, device.isExposureModeSupported(.locked) {
            device.exposureMode = .locked
        } else if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        let appliedZoom = ZoomMath.clamp(zoom, min: Double(device.minAvailableVideoZoomFactor), max: Double(device.maxAvailableVideoZoomFactor))
        device.videoZoomFactor = CGFloat(appliedZoom)
        let appliedLock = device.exposureMode == .locked
        device.unlockForConfiguration()
        configureMovieConnection()

        return CameraCapabilities(
            resolutions: available,
            frameRates: FormatSelection.availableFrameRates(for: wantedResolution, in: infos),
            activeResolution: wantedResolution,
            activeFrameRate: choice.frameRate,
            minZoom: Double(device.minAvailableVideoZoomFactor),
            maxZoom: Double(device.maxAvailableVideoZoomFactor),
            hasAudio: audioInput != nil,
            zoom: appliedZoom,
            exposureLocked: appliedLock
        )
    }

    // MARK: Camera controls

    func setZoom(_ factor: Double) throws(CameraError) {
        guard let device = videoDevice else { throw .notRunning }
        let clamped = ZoomMath.clamp(factor, min: Double(device.minAvailableVideoZoomFactor), max: Double(device.maxAvailableVideoZoomFactor))
        try withLockedDevice(device, step: "setting zoom") { $0.videoZoomFactor = CGFloat(clamped) }
    }

    /// `devicePoint` is already converted from preview-layer space (0...1, sensor orientation).
    func focusAndExpose(at devicePoint: CGPoint, exposureLocked: Bool) throws(CameraError) {
        guard let device = videoDevice else { throw .notRunning }
        try withLockedDevice(device, step: "setting the focus point") { device in
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = devicePoint
                device.focusMode = .autoFocus
            }
            if !exposureLocked, device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
                device.exposurePointOfInterest = devicePoint
                device.exposureMode = .autoExpose
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    func setExposureLocked(_ locked: Bool) throws(CameraError) {
        guard let device = videoDevice else { throw .notRunning }
        let mode: AVCaptureDevice.ExposureMode = locked ? .locked : .continuousAutoExposure
        guard device.isExposureModeSupported(mode) else {
            throw .exposureModeUnsupported(mode: locked ? "locked" : "continuous auto")
        }
        try withLockedDevice(device, step: "changing the exposure lock") { $0.exposureMode = mode }
    }

    // MARK: Recording

    func startRecording(to url: URL, rotationAngle: CGFloat) throws(CameraError) {
        guard isConfigured, session.isRunning else { throw .notRunning }
        guard !movieOutput.isRecording else { throw .alreadyRecording }
        if let connection = movieOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(rotationAngle) {
                connection.videoRotationAngle = rotationAngle
            }
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirroringSupported { connection.isVideoMirrored = false }
        }
        let continuation = eventContinuation
        let delegate = RecordingDelegate(
            onStart: { url in continuation.yield(.recordingStarted(url: url)) },
            onFinish: { url, error in
                continuation.yield(.recordingFinished(url: url, error: Self.recordingError(from: error)))
            }
        )
        recordingDelegate = delegate
        movieOutput.startRecording(to: url, recordingDelegate: delegate)
    }

    func stopRecording() {
        guard movieOutput.isRecording else { return }
        movieOutput.stopRecording()
    }

    // MARK: Private

    /// Video input and movie output are required. Audio is optional: a failure there is returned so
    /// the camera keeps running video-only. The configuration is always committed.
    private func addInputsAndOutput(video device: AVCaptureDevice, withAudio: Bool) throws(CameraError) -> CameraError? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresApplicationAudioSession = false
        session.usesApplicationAudioSession = true
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw .cannotAddInput(device: device.localizedName, underlying: String(describing: error))
        }
        guard session.canAddInput(input) else {
            throw .cannotAddInput(device: device.localizedName, underlying: "canAddInput returned false")
        }
        session.addInput(input)
        var audioProblem: CameraError?
        if withAudio {
            do {
                try addAudioInput()
            } catch {
                audioProblem = error
            }
        }
        guard session.canAddOutput(movieOutput) else { throw .cannotAddOutput }
        session.addOutput(movieOutput)
        return audioProblem
    }

    private func configureMovieConnection() {
        guard let connection = movieOutput.connection(with: .video) else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        if connection.isVideoMirroringSupported { connection.isVideoMirrored = false }
    }

    private func configureAudioSession() throws(CameraError) {
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker])
            try audio.setActive(true)
        } catch {
            throw .configurationFailed(step: "setting up the audio session", underlying: String(describing: error))
        }
    }

    private func addAudioInput() throws(CameraError) {
        guard let mic = AVCaptureDevice.default(for: .audio) else { throw .noMicrophone }
        do {
            let input = try AVCaptureDeviceInput(device: mic)
            guard session.canAddInput(input) else {
                throw CameraError.cannotAddInput(device: mic.localizedName, underlying: "canAddInput returned false")
            }
            session.addInput(input)
            audioInput = input
        } catch let error as CameraError {
            throw error
        } catch {
            throw .cannotAddInput(device: mic.localizedName, underlying: String(describing: error))
        }
    }

    /// Rebuilds the audio input so a new route (AirPods connected or removed) is picked up, and
    /// retries one that failed before. Skipped during a take: the capture audio device follows the
    /// route on its own, and swapping inputs mid-recording would end the file.
    private func refreshAudioInput() {
        guard isConfigured, wantsAudio, !movieOutput.isRecording else { return }
        let hadAudio = audioInput != nil
        session.beginConfiguration()
        if let old = audioInput { session.removeInput(old) }
        audioInput = nil
        do {
            try addAudioInput()
        } catch {
            eventContinuation.yield(.videoOnly(Self.videoOnlyReason(error)))
        }
        session.commitConfiguration()
        let hasAudio = audioInput != nil
        if hasAudio != hadAudio { eventContinuation.yield(.audioAvailabilityChanged(hasAudio: hasAudio)) }
    }

    private func withLockedDevice(_ device: AVCaptureDevice, step: String, _ change: (AVCaptureDevice) -> Void) throws(CameraError) {
        do {
            try device.lockForConfiguration()
        } catch {
            throw .configurationFailed(step: step, underlying: String(describing: error))
        }
        change(device)
        device.unlockForConfiguration()
    }

    /// Notifications are posted on arbitrary threads. Each observer yields synchronously into one
    /// stream that a single task drains in order, so a late "interrupted" can never overtake the
    /// "interruption ended" that followed it (one Task per notification gave no ordering).
    private enum SessionSignal: Sendable {
        case interrupted(AVCaptureSession.InterruptionReason?)
        case interruptionEnded
        case runtimeError(code: Int, description: String)
        case routeChanged(AVAudioSession.RouteChangeReason?)
        case mediaServicesReset
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let (signals, continuation) = AsyncStream.makeStream(of: SessionSignal.self, bufferingPolicy: .unbounded)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
                .flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            continuation.yield(.interrupted(reason))
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { _ in
            continuation.yield(.interruptionEnded)
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            continuation.yield(.runtimeError(code: error?.code.rawValue ?? -1, description: error?.localizedDescription ?? "Unknown capture error"))
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            continuation.yield(.routeChanged(reason))
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { _ in
            continuation.yield(.mediaServicesReset)
        })
        signalTask = Task { [weak self] in
            for await signal in signals {
                await self?.handle(signal)
            }
        }
    }

    private func handle(_ signal: SessionSignal) {
        switch signal {
        case let .interrupted(reason): handleInterruption(reason)
        case .interruptionEnded: handleInterruptionEnded()
        case let .runtimeError(code, description): handleRuntimeError(code: code, description: description)
        case let .routeChanged(reason): handleRouteChange(reason)
        case .mediaServicesReset: handleMediaServicesReset()
        }
    }

    private func handleInterruption(_ reason: AVCaptureSession.InterruptionReason?) {
        let text: String = switch reason {
        case .audioDeviceInUseByAnotherClient: "Microphone in use by another app"
        case .videoDeviceInUseByAnotherClient: "Camera in use by another app"
        case .videoDeviceNotAvailableWithMultipleForegroundApps: "Camera unavailable while multitasking"
        case .videoDeviceNotAvailableDueToSystemPressure: "Camera paused: device too hot"
        case .videoDeviceNotAvailableInBackground: "Camera paused in background"
        default: "Camera interrupted"
        }
        eventContinuation.yield(.interrupted(reason: text))
    }

    private func handleInterruptionEnded() {
        eventContinuation.yield(.interruptionEnded)
        restartIfNeeded()
    }

    private func handleRuntimeError(code: Int, description: String) {
        eventContinuation.yield(.runtimeError(.runtimeError(code: code, underlying: description)))
        if code == AVError.Code.mediaServicesWereReset.rawValue {
            handleMediaServicesReset()
            return
        }
        restartIfNeeded()
    }

    private func handleMediaServicesReset() {
        do {
            try configureAudioSession()
        } catch {
            eventContinuation.yield(.runtimeError(error))
        }
        refreshAudioInput()
        restartIfNeeded()
    }

    private func handleRouteChange(_ reason: AVAudioSession.RouteChangeReason?) {
        // Rebuilding the input can itself post route-configuration changes, so only a real device
        // change triggers a refresh: one with a different input port, or any while audio is missing.
        let portUID = Self.currentInputPortUID()
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            if portUID != lastInputPortUID || audioInput == nil { refreshAudioInput() }
        default:
            break
        }
        lastInputPortUID = portUID
        eventContinuation.yield(.audioRouteChanged(inputName: Self.currentInputName()))
        restartIfNeeded()
    }

    private func restartIfNeeded() {
        guard isConfigured, !session.isRunning, !session.isInterrupted else { return }
        session.startRunning()
        if session.isRunning { eventContinuation.yield(.sessionRestarted) }
    }

    private nonisolated static func videoOnlyReason(_ error: CameraError) -> CameraError {
        switch error {
        case .microphoneAccessDenied, .noMicrophone, .audioUnavailable: error
        default: .audioUnavailable(underlying: error.errorDescription ?? String(describing: error))
        }
    }

    private nonisolated static func currentInputPortUID() -> String? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid
    }

    nonisolated static func currentInputName() -> String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "No microphone"
    }

    private static func requestAccess(for type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: type)
        default: false
        }
    }

    private static func info(for format: AVCaptureDevice.Format) -> CaptureFormatInfo {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        let eightBit = subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        return CaptureFormatInfo(
            width: Int(dimensions.width),
            height: Int(dimensions.height),
            rateRanges: format.videoSupportedFrameRateRanges.map {
                CaptureFormatInfo.RateRange(min: $0.minFrameRate, max: $0.maxFrameRate)
            },
            isVideoBinned: format.isVideoBinned,
            isEightBit: eightBit
        )
    }

    /// AVFoundation reports some finished-with-warning files as errors. The file is still usable when
    /// AVErrorRecordingSuccessfullyFinishedKey is true.
    private nonisolated static func recordingError(from error: (any Error)?) -> CameraError? {
        guard let error else { return nil }
        let nsError = error as NSError
        if nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true { return nil }
        return .recordingFailed(underlying: "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
    }
}

private final class RecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, Sendable {
    private let onStart: @Sendable (URL) -> Void
    private let onFinish: @Sendable (URL, (any Error)?) -> Void

    init(onStart: @escaping @Sendable (URL) -> Void, onFinish: @escaping @Sendable (URL, (any Error)?) -> Void) {
        self.onStart = onStart
        self.onFinish = onFinish
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        onStart(fileURL)
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: (any Error)?) {
        onFinish(outputFileURL, error)
    }
}

enum ZoomMath {
    static func clamp(_ factor: Double, min lower: Double, max upper: Double) -> Double {
        Swift.min(Swift.max(factor, lower), upper)
    }

    /// Pinch scale is relative to the zoom when the pinch began.
    static func zoom(startingAt start: Double, pinchScale: Double, min lower: Double, max upper: Double) -> Double {
        clamp(start * pinchScale, min: lower, max: upper)
    }
}
