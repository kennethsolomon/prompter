import Foundation

enum VideoResolution: String, Codable, CaseIterable, Sendable, Identifiable {
    case hd1080 = "1080p"
    case uhd4K = "4K"

    var id: String { rawValue }

    /// Landscape sensor dimensions as AVCaptureDevice.Format reports them.
    var dimensions: (width: Int, height: Int) {
        switch self {
        case .hd1080: (1920, 1080)
        case .uhd4K: (3840, 2160)
        }
    }
}

enum FrameRate: Int, Codable, CaseIterable, Sendable, Identifiable, Comparable {
    case fps24 = 24
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }

    static func < (lhs: FrameRate, rhs: FrameRate) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Plain value copy of the parts of AVCaptureDevice.Format that matter for choosing one,
/// so the choice can be unit tested without a camera.
struct CaptureFormatInfo: Equatable, Sendable {
    struct RateRange: Equatable, Sendable {
        let min: Double
        let max: Double

        func contains(_ rate: Double) -> Bool { rate >= min - 0.01 && rate <= max + 0.01 }
    }

    let width: Int
    let height: Int
    let rateRanges: [RateRange]
    let isVideoBinned: Bool
    /// 8-bit 4:2:0 formats are what the movie output records best. 10-bit/HDR formats are skipped
    /// unless nothing else exists for that size.
    let isEightBit: Bool

    func supports(_ rate: FrameRate) -> Bool {
        rateRanges.contains { $0.contains(Double(rate.rawValue)) }
    }
}

struct FormatChoice: Equatable, Sendable {
    let formatIndex: Int
    let frameRate: FrameRate
}

enum FormatSelection {
    static func matches(_ format: CaptureFormatInfo, _ resolution: VideoResolution) -> Bool {
        let target = resolution.dimensions
        return (format.width == target.width && format.height == target.height)
            || (format.width == target.height && format.height == target.width)
    }

    static func availableResolutions(in formats: [CaptureFormatInfo]) -> [VideoResolution] {
        VideoResolution.allCases.filter { resolution in
            formats.contains { matches($0, resolution) && !supportedRates(for: $0).isEmpty }
        }
    }

    /// Frame rates (of 24/30/60) that at least one format of this resolution supports.
    static func availableFrameRates(for resolution: VideoResolution, in formats: [CaptureFormatInfo]) -> [FrameRate] {
        let rates = formats.filter { matches($0, resolution) }.flatMap(supportedRates(for:))
        return Array(Set(rates)).sorted()
    }

    /// Best format for the request. If the requested rate is unavailable at that resolution, falls back
    /// to the highest available rate below it, then to the lowest above it.
    static func choose(resolution: VideoResolution, frameRate: FrameRate, in formats: [CaptureFormatInfo]) -> FormatChoice? {
        let available = availableFrameRates(for: resolution, in: formats)
        guard let rate = resolvedRate(requested: frameRate, available: available) else { return nil }
        let candidates = formats.indices.filter { matches(formats[$0], resolution) && formats[$0].supports(rate) }
        let best = candidates.min { lhs, rhs in
            let a = formats[lhs]
            let b = formats[rhs]
            if a.isEightBit != b.isEightBit { return a.isEightBit }
            if a.isVideoBinned != b.isVideoBinned { return !a.isVideoBinned }
            return lhs < rhs
        }
        return best.map { FormatChoice(formatIndex: $0, frameRate: rate) }
    }

    static func resolvedRate(requested: FrameRate, available: [FrameRate]) -> FrameRate? {
        if available.contains(requested) { return requested }
        if let lower = available.filter({ $0 < requested }).max() { return lower }
        return available.min()
    }

    private static func supportedRates(for format: CaptureFormatInfo) -> [FrameRate] {
        FrameRate.allCases.filter(format.supports)
    }
}
