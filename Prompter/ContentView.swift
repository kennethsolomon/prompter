import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var showScripts = false
    @State private var focusIndicator: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                cameraLayer
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    TeleprompterOverlay(text: model.selectedScript?.body ?? "", settings: model.settings, controller: model.teleprompter)
                        .frame(height: proxy.size.height * model.settings.textAreaHeight)
                    statusBar
                    Spacer(minLength: 0)
                    if model.showAdjustments {
                        AdjustmentsPanel(model: model)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    controls
                }

                if case let .countdown(remaining) = model.recordingState {
                    Text("\(remaining)")
                        .font(.system(size: 140, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(radius: 10)
                        .contentTransition(.numericText(countsDown: true))
                        .allowsHitTesting(false)
                }

                if let banner = model.banner {
                    BannerView(banner: banner, onAction: handle, onDismiss: { model.banner = nil })
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 110)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.showAdjustments)
        .animation(.easeInOut(duration: 0.2), value: model.recordingState)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showScripts) {
            ScriptsView(model: model)
        }
        .alert(pendingTakesTitle, isPresented: $model.showPendingTakesPrompt) {
            Button("Save to Photos") { model.saveAllPendingTakes() }
            Button("Discard", role: .destructive) { model.discardAllPendingTakes() }
            Button("Later", role: .cancel) {}
        } message: {
            Text("These takes were recorded but are not in Photos yet. Discard deletes them.")
        }
        .task { await model.start() }
    }

    @ViewBuilder private var cameraLayer: some View {
        switch model.cameraState {
        case .ready, .starting:
            CameraPreviewView(
                session: model.camera.sessionHandle,
                onLayerReady: { model.attach(previewLayer: $0) },
                onTap: { devicePoint, viewPoint in
                    model.focus(atDevicePoint: devicePoint)
                    showFocus(at: viewPoint)
                },
                onPinchBegan: model.pinchBegan,
                onPinchChanged: model.pinchChanged(scale:)
            )
            .overlay {
                if let point = focusIndicator {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(.yellow, lineWidth: 1.5)
                        .frame(width: 72, height: 72)
                        .position(point)
                        .allowsHitTesting(false)
                }
            }
        case let .unavailable(error):
            CameraPlaceholderView(message: error.localizedDescription)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if case let .recording(startedAt) = model.recordingState {
                RecordingTimer(startedAt: startedAt)
            }
            if model.recordingState == .rehearsing {
                chip("Rehearsal, not recording", systemImage: "play.circle")
            }
            if let capabilities = model.capabilities {
                chip("\(capabilities.activeResolution.rawValue) \(capabilities.activeFrameRate.rawValue)", systemImage: "video")
                chip(model.audioInputName, systemImage: capabilities.hasAudio ? "mic" : "mic.slash")
            }
            if model.zoom > 1.01 {
                chip(String(format: "%.1fx", model.zoom), systemImage: "plus.magnifyingglass")
            }
            if let interruption = model.interruption {
                chip(interruption, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if model.recordingState == .saving {
                chip("Saving to Photos", systemImage: "square.and.arrow.down")
            }
            if model.recordingState == .idle, !model.pendingTakes.isEmpty {
                Button { model.showPendingTakesPrompt = true } label: {
                    chip(pendingTakesTitle, systemImage: "tray.full")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        HStack(alignment: .center) {
            Button { showScripts = true } label: {
                controlIcon("text.alignleft", label: "Scripts")
            }
            Button { model.teleprompter.backToStart() } label: {
                controlIcon("backward.end.fill", label: "Back to start")
            }
            Spacer()
            RecordButton(state: model.recordingState, cameraAvailable: model.capabilities != nil, action: model.recordButtonTapped)
            Spacer()
            Button { model.teleprompter.toggle() } label: {
                controlIcon(model.teleprompter.isRunning ? "pause.fill" : "play.fill", label: model.teleprompter.isRunning ? "Pause scroll" : "Play scroll")
            }
            Button { model.showAdjustments.toggle() } label: {
                controlIcon("slider.horizontal.3", label: "Adjust")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func controlIcon(_ systemImage: String, label: String) -> some View {
        Image(systemName: systemImage)
            .font(.title3)
            .frame(width: 48, height: 48)
            .background(.ultraThinMaterial, in: Circle())
            .foregroundStyle(.white)
            .accessibilityLabel(label)
    }

    private func chip(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.5), in: Capsule())
            .foregroundStyle(.white)
    }

    private func showFocus(at point: CGPoint) {
        focusIndicator = point
        Task {
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return // view went away; nothing to hide
            }
            if focusIndicator == point { focusIndicator = nil }
        }
    }

    private var pendingTakesTitle: String {
        model.pendingTakes.count == 1 ? "1 unsaved take" : "\(model.pendingTakes.count) unsaved takes"
    }

    private func handle(_ action: Banner.Action) {
        switch action {
        case .savePendingTakes:
            model.banner = nil
            model.saveAllPendingTakes()
        }
    }
}

private struct RecordButton: View {
    let state: RecordingState
    let cameraAvailable: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                switch state {
                case .recording:
                    RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                case .countdown, .rehearsing:
                    Image(systemName: "xmark").font(.title.bold()).foregroundStyle(.white)
                case .saving:
                    ProgressView().tint(.white)
                case .idle:
                    Circle().fill(cameraAvailable ? .red : .gray).frame(width: 62, height: 62)
                }
            }
        }
        .disabled(state == .saving)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch state {
        case .idle: cameraAvailable ? "Record" : "Rehearse"
        case .countdown, .rehearsing: "Cancel"
        case .recording: "Stop recording"
        case .saving: "Saving"
        }
    }
}

private struct RecordingTimer: View {
    let startedAt: Date?

    var body: some View {
        TimelineView(.periodic(from: startedAt ?? Date(), by: 1)) { context in
            let elapsed = startedAt.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
            Label(Self.format(elapsed), systemImage: "record.circle.fill")
                .font(.caption.weight(.bold).monospacedDigit())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.red, in: Capsule())
                .foregroundStyle(.white)
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct BannerView: View {
    let banner: Banner
    let onAction: (Banner.Action) -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: banner.kind == .error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(banner.kind == .error ? .orange : .green)
            Text(banner.message).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            if let action = banner.action {
                Button("Retry") { onAction(action) }.font(.footnote.bold())
            }
            Button("Dismiss", systemImage: "xmark", action: onDismiss)
                .labelStyle(.iconOnly)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
    }
}

private struct CameraPlaceholderView: View {
    let message: String

    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo.opacity(0.6), .black], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 10) {
                Image(systemName: "video.slash").font(.system(size: 44))
                Text("Camera unavailable").font(.headline)
                Text(message).font(.footnote).multilineTextAlignment(.center).padding(.horizontal, 40)
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 180)
        }
    }
}
