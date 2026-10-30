import AVFoundation
import SwiftUI

/// Live camera preview. The teleprompter is drawn by SwiftUI on top of this layer, never into the
/// capture pipeline, which is why recordings stay clean.
struct CameraPreviewView: UIViewRepresentable {
    let session: SessionHandle
    let onLayerReady: (AVCaptureVideoPreviewLayer) -> Void
    let onTap: (_ devicePoint: CGPoint, _ viewPoint: CGPoint) -> Void
    let onPinchBegan: () -> Void
    let onPinchChanged: (Double) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session.session
        view.previewLayer.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinched(_:)))
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pinch)
        onLayerReady(view.previewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject {
        var parent: CameraPreviewView

        init(parent: CameraPreviewView) {
            self.parent = parent
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? PreviewUIView else { return }
            let point = recognizer.location(in: view)
            parent.onTap(view.previewLayer.captureDevicePointConverted(fromLayerPoint: point), point)
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began: parent.onPinchBegan()
            case .changed: parent.onPinchChanged(Double(recognizer.scale))
            default: break
            }
        }
    }
}

final class PreviewUIView: UIView {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        guard let layer = layer as? AVCaptureVideoPreviewLayer else {
            fatalError("PreviewUIView.layerClass must be AVCaptureVideoPreviewLayer, got \(type(of: layer))")
        }
        return layer
    }
}
