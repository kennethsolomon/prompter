import SwiftUI

/// Non-modal panel over the lower half of the screen. It never stops the capture session, so every
/// teleprompter setting can be changed mid-take. Format changes are locked while recording.
struct AdjustmentsPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Adjust").font(.headline)
                Spacer()
                Button("Done") { model.showAdjustments = false }
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section("Teleprompter")
                    slider("Speed", value: $model.settings.scrollSpeed, range: AppSettings.speedRange, format: "%.0f pt/s")
                    slider("Font size", value: $model.settings.fontSize, range: AppSettings.fontSizeRange, format: "%.0f pt")
                    slider("Line spacing", value: $model.settings.lineSpacing, range: AppSettings.lineSpacingRange, format: "%.0f pt")
                    slider("Text opacity", value: $model.settings.textOpacity, range: AppSettings.opacityRange, format: "%.0f%%", scale: 100)
                    slider("Background dim", value: $model.settings.backgroundDim, range: AppSettings.dimRange, format: "%.0f%%", scale: 100)
                    slider("Text area height", value: $model.settings.textAreaHeight, range: AppSettings.areaHeightRange, format: "%.0f%%", scale: 100)
                    Toggle("Current-line guide", isOn: $model.settings.showGuide)
                    Toggle("Mirror text (for a beam-splitter rig)", isOn: $model.settings.mirrorText)

                    section("Camera")
                    Toggle("Mirror preview (file is never mirrored)", isOn: $model.settings.mirrorPreview)
                    Toggle("Lock exposure", isOn: $model.exposureLocked)
                        .disabled(model.capabilities == nil)
                    cameraFormatPickers
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .frame(maxHeight: 380)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal, 8)
    }

    @ViewBuilder private var cameraFormatPickers: some View {
        if let capabilities = model.capabilities {
            Picker("Resolution", selection: $model.settings.resolution) {
                ForEach(capabilities.resolutions) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(model.isRecording)
            Picker("Frame rate", selection: $model.settings.frameRate) {
                ForEach(capabilities.frameRates) { Text("\($0.rawValue) fps").tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(model.isRecording)
            if model.isRecording {
                Text("Resolution and frame rate are locked while recording.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            Text("Camera unavailable, so resolution and frame rate cannot be set.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String, scale: Double = 1) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue * scale)).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Slider(value: value, in: range)
        }
    }
}
