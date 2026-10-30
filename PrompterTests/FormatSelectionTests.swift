import Testing
@testable import Prompter

struct FormatSelectionTests {
    private func format(_ width: Int, _ height: Int, maxFPS: Double, minFPS: Double = 1, binned: Bool = false, eightBit: Bool = true) -> CaptureFormatInfo {
        CaptureFormatInfo(width: width, height: height, rateRanges: [.init(min: minFPS, max: maxFPS)], isVideoBinned: binned, isEightBit: eightBit)
    }

    /// Roughly what a modern front camera reports: 1080p up to 60, 4K only up to 30, a 4:3 photo format.
    private var typicalFront: [CaptureFormatInfo] {
        [
            format(1280, 720, maxFPS: 60),
            format(1920, 1080, maxFPS: 30),
            format(1920, 1080, maxFPS: 60, binned: true),
            format(1920, 1080, maxFPS: 60),
            format(3840, 2160, maxFPS: 30),
            format(3840, 2160, maxFPS: 30, eightBit: false),
            format(4032, 3024, maxFPS: 30),
        ]
    }

    @Test func listsOnlyResolutionsThatExist() {
        #expect(FormatSelection.availableResolutions(in: typicalFront) == [.hd1080, .uhd4K])
        #expect(FormatSelection.availableResolutions(in: [format(1280, 720, maxFPS: 60)]).isEmpty)
    }

    @Test func listsOnlySupportedFrameRates() {
        #expect(FormatSelection.availableFrameRates(for: .hd1080, in: typicalFront) == [.fps24, .fps30, .fps60])
        #expect(FormatSelection.availableFrameRates(for: .uhd4K, in: typicalFront) == [.fps24, .fps30])
    }

    @Test func rateRangeMinimumIsRespected() {
        let formats = [format(1920, 1080, maxFPS: 60, minFPS: 30)]
        #expect(FormatSelection.availableFrameRates(for: .hd1080, in: formats) == [.fps30, .fps60])
    }

    @Test func choosesUnbinnedEightBitFormat() {
        let choice = FormatSelection.choose(resolution: .hd1080, frameRate: .fps60, in: typicalFront)
        #expect(choice == FormatChoice(formatIndex: 3, frameRate: .fps60))
    }

    @Test func prefersEightBitAt4K() {
        let choice = FormatSelection.choose(resolution: .uhd4K, frameRate: .fps30, in: typicalFront)
        #expect(choice == FormatChoice(formatIndex: 4, frameRate: .fps30))
    }

    @Test func fallsBackToHighestLowerRate() {
        let choice = FormatSelection.choose(resolution: .uhd4K, frameRate: .fps60, in: typicalFront)
        #expect(choice?.frameRate == .fps30)
        #expect(choice?.formatIndex == 4)
    }

    @Test func fallsBackUpWhenNothingLower() {
        #expect(FormatSelection.resolvedRate(requested: .fps24, available: [.fps30, .fps60]) == .fps30)
        #expect(FormatSelection.resolvedRate(requested: .fps60, available: []) == nil)
    }

    @Test func fourKSixtyWhenTheDeviceHasIt() {
        let formats = typicalFront + [format(3840, 2160, maxFPS: 60)]
        #expect(FormatSelection.availableFrameRates(for: .uhd4K, in: formats).contains(.fps60))
        #expect(FormatSelection.choose(resolution: .uhd4K, frameRate: .fps60, in: formats) == FormatChoice(formatIndex: 7, frameRate: .fps60))
    }

    @Test func acceptsPortraitReportedDimensions() {
        let formats = [format(1080, 1920, maxFPS: 30)]
        #expect(FormatSelection.availableResolutions(in: formats) == [.hd1080])
    }

    @Test func noFormatForMissingResolution() {
        #expect(FormatSelection.choose(resolution: .uhd4K, frameRate: .fps30, in: [format(1920, 1080, maxFPS: 30)]) == nil)
    }

    @Test func zoomClampsToDeviceRange() {
        #expect(ZoomMath.zoom(startingAt: 2, pinchScale: 3, min: 1, max: 5) == 5)
        #expect(ZoomMath.zoom(startingAt: 2, pinchScale: 0.1, min: 1, max: 5) == 1)
        #expect(ZoomMath.zoom(startingAt: 2, pinchScale: 1.5, min: 1, max: 5) == 3)
    }
}
