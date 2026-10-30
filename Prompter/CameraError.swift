import Foundation

enum CameraError: LocalizedError, Equatable {
    case unavailableInSimulator
    case noFrontCamera
    case cameraAccessDenied
    case cannotAddInput(device: String, underlying: String)
    case cannotAddOutput
    case noFormat(resolution: String, frameRate: Int)
    case configurationFailed(step: String, underlying: String)
    case alreadyRecording
    case notRunning
    case recordingFailed(underlying: String)
    case runtimeError(code: Int, underlying: String)
    case audioUnavailable(underlying: String)
    case exposureModeUnsupported(mode: String)

    var errorDescription: String? {
        switch self {
        case .unavailableInSimulator:
            "The Simulator has no camera. Scripts and the teleprompter still work."
        case .noFrontCamera:
            "No front camera was found on this device."
        case .cameraAccessDenied:
            "Camera access is off. Turn it on in Settings > Privacy & Security > Camera > Prompter."
        case let .cannotAddInput(device, underlying):
            "Could not connect \(device) to the capture session. (\(underlying))"
        case .cannotAddOutput:
            "Could not add the movie recorder to the capture session."
        case let .noFormat(resolution, frameRate):
            "The front camera has no \(resolution) format at \(frameRate) fps."
        case let .configurationFailed(step, underlying):
            "Camera setup failed while \(step). (\(underlying))"
        case .alreadyRecording:
            "A recording is already in progress."
        case .notRunning:
            "The camera is not running yet."
        case let .recordingFailed(underlying):
            "The recording failed. (\(underlying))"
        case let .runtimeError(code, underlying):
            "The camera stopped unexpectedly (error \(code)). \(underlying)"
        case let .audioUnavailable(underlying):
            "The microphone could not be set up, so takes will record video without sound. \(underlying)"
        case let .exposureModeUnsupported(mode):
            "The front camera does not support \(mode) exposure."
        }
    }
}
