import Foundation

/// Everything the user can adjust, persisted between launches. Decoding fills any missing key with
/// its default, so adding a setting in a later version never wipes the saved ones.
struct AppSettings: Equatable, Sendable {
    static let currentVersion = 1

    var version = AppSettings.currentVersion
    // Teleprompter
    var scrollSpeed: Double = 40 // points per second
    var fontSize: Double = 34
    var lineSpacing: Double = 8
    var textOpacity: Double = 1
    var backgroundDim: Double = 0.45
    var textAreaHeight: Double = 0.38 // fraction of screen height
    var showGuide = true
    var mirrorText = false
    // Camera
    var resolution: VideoResolution = .hd1080
    var frameRate: FrameRate = .fps30
    var mirrorPreview = true
    // Scripts
    var selectedScriptID: UUID?

    static let speedRange: ClosedRange<Double> = 5...200
    static let fontSizeRange: ClosedRange<Double> = 18...80
    static let lineSpacingRange: ClosedRange<Double> = 0...40
    static let opacityRange: ClosedRange<Double> = 0.2...1
    static let dimRange: ClosedRange<Double> = 0...0.9
    static let areaHeightRange: ClosedRange<Double> = 0.2...0.8
}

extension AppSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, scrollSpeed, fontSize, lineSpacing, textOpacity, backgroundDim, textAreaHeight
        case showGuide, mirrorText, resolution, frameRate, mirrorPreview, selectedScriptID
    }

    init(from decoder: Decoder) throws {
        let defaults = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = AppSettings.currentVersion
        scrollSpeed = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? defaults.scrollSpeed, to: Self.speedRange)
        fontSize = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? defaults.fontSize, to: Self.fontSizeRange)
        lineSpacing = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? defaults.lineSpacing, to: Self.lineSpacingRange)
        textOpacity = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .textOpacity) ?? defaults.textOpacity, to: Self.opacityRange)
        backgroundDim = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .backgroundDim) ?? defaults.backgroundDim, to: Self.dimRange)
        textAreaHeight = Self.clamp(try c.decodeIfPresent(Double.self, forKey: .textAreaHeight) ?? defaults.textAreaHeight, to: Self.areaHeightRange)
        showGuide = try c.decodeIfPresent(Bool.self, forKey: .showGuide) ?? defaults.showGuide
        mirrorText = try c.decodeIfPresent(Bool.self, forKey: .mirrorText) ?? defaults.mirrorText
        resolution = try c.decodeIfPresent(VideoResolution.self, forKey: .resolution) ?? defaults.resolution
        frameRate = try c.decodeIfPresent(FrameRate.self, forKey: .frameRate) ?? defaults.frameRate
        mirrorPreview = try c.decodeIfPresent(Bool.self, forKey: .mirrorPreview) ?? defaults.mirrorPreview
        selectedScriptID = try c.decodeIfPresent(UUID.self, forKey: .selectedScriptID)
    }

    /// Saved values outside the slider ranges (older builds, hand-edited defaults) are pulled back in.
    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

enum SettingsError: LocalizedError {
    case decodingFailed(key: String, underlying: String)
    case encodingFailed(underlying: String)

    var errorDescription: String? {
        switch self {
        case let .decodingFailed(key, underlying):
            "Saved settings under \"\(key)\" could not be read, so defaults are in use. (\(underlying))"
        case let .encodingFailed(underlying):
            "Settings could not be saved. (\(underlying))"
        }
    }
}

/// Stores AppSettings as JSON in UserDefaults. Inject a suite in tests.
struct SettingsStore {
    static let defaultKey = "prompter.settings"

    let defaults: UserDefaults
    let key: String

    init(defaults: UserDefaults = .standard, key: String = SettingsStore.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    /// Returns defaults when nothing is saved yet. Throws when saved data is unreadable.
    func load() throws(SettingsError) -> AppSettings {
        guard let data = defaults.data(forKey: key) else { return AppSettings() }
        do {
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            throw .decodingFailed(key: key, underlying: String(describing: error))
        }
    }

    func save(_ settings: AppSettings) throws(SettingsError) {
        do {
            defaults.set(try JSONEncoder().encode(settings), forKey: key)
        } catch {
            throw .encodingFailed(underlying: String(describing: error))
        }
    }
}
