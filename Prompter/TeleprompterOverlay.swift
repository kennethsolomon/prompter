import SwiftUI

/// The script area pinned to the top of the screen, close to the front camera so your eyes stay
/// near the lens. Tap to pause or resume, drag to scrub.
struct TeleprompterOverlay: View {
    let text: String
    let settings: AppSettings
    let controller: TeleprompterController

    /// The current line sits this far down the text area.
    static let guideFraction = 0.28

    @State private var lastDragTranslation: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let guideY = proxy.size.height * Self.guideFraction
            ZStack(alignment: .topLeading) {
                Color.black.opacity(settings.backgroundDim)

                ScrollingText(text: text, settings: settings, controller: controller, guideY: guideY, width: proxy.size.width)

                if settings.showGuide {
                    GuideMarker()
                        .frame(width: proxy.size.width, height: 14)
                        .offset(y: guideY - 7 + settings.fontSize * 0.6)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { controller.toggle() }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        controller.beginScrub()
                        let delta = lastDragTranslation - value.translation.height
                        lastDragTranslation = value.translation.height
                        controller.scrub(by: Double(delta))
                    }
                    .onEnded { _ in
                        lastDragTranslation = 0
                        controller.endScrub()
                    }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Script")
        .accessibilityHint("Tap to pause or resume scrolling. Drag to scrub.")
    }
}

/// Only this view reads the per-frame offset, so nothing else re-renders while scrolling.
private struct ScrollingText: View {
    let text: String
    let settings: AppSettings
    let controller: TeleprompterController
    let guideY: CGFloat
    let width: CGFloat

    var body: some View {
        Text(text.isEmpty ? "Add a script from the Scripts button." : text)
            .font(.system(size: settings.fontSize, weight: .semibold))
            .lineSpacing(settings.lineSpacing)
            .foregroundStyle(.white.opacity(settings.textOpacity))
            .shadow(color: .black.opacity(0.6), radius: 2)
            .multilineTextAlignment(.leading)
            .frame(width: max(0, width - 40), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                controller.setContentHeight(Double(height))
            }
            .scaleEffect(x: settings.mirrorText ? -1 : 1, y: 1)
            .padding(.horizontal, 20)
            .offset(y: guideY - CGFloat(controller.offset))
            .allowsHitTesting(false)
    }
}

private struct GuideMarker: View {
    var body: some View {
        HStack(spacing: 0) {
            Triangle().fill(.yellow).frame(width: 10, height: 14)
            Rectangle().fill(.yellow.opacity(0.35)).frame(height: 1)
            Triangle().fill(.yellow).frame(width: 10, height: 14).rotationEffect(.degrees(180))
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
