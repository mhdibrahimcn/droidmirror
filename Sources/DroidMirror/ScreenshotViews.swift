import AppKit
import SwiftUI

/// Brief white flash over the phone screen when a screenshot is taken.
struct ShutterFlash: View {
    let count: Int
    @State private var opacity = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.white
            .opacity(opacity)
            .allowsHitTesting(false)
            .onChange(of: count) {
                opacity = reduceMotion ? 0.35 : 0.85
                withAnimation(.easeOut(duration: reduceMotion ? 0.25 : 0.4)) { opacity = 0 }
            }
    }
}

/// Floating screenshot thumbnail, like macOS: click opens Preview, drag out drops the PNG,
/// hover shows Save and ×. Dismisses itself after ~5 s unless the pointer is on it.
struct ScreenshotThumbnail: View {
    @ObservedObject var model: AppModel
    let shot: AppModel.Screenshot
    let width: CGFloat
    @State private var hover = false

    private var aspect: CGFloat {
        let s = shot.image.size
        return s.height > 0 ? s.width / s.height : 0.46
    }

    var body: some View {
        Image(nsImage: shot.image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(aspect, contentMode: .fit)
            .frame(width: width)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
            .overlay(alignment: .topLeading) {
                if hover {
                    Button(action: model.dismissScreenshot) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .frame(width: 18, height: 18)
                            .background(.black.opacity(0.75), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -7, y: -7)
                    .accessibilityLabel("Dismiss screenshot")
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                if hover {
                    Button(action: model.saveScreenshot) {
                        Text(shot.savedURL == nil ? "Save" : "Show")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.black.opacity(0.75), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 8)
                    .help(shot.savedURL == nil ? "Save to Desktop" : "Show in Finder")
                    .transition(.opacity)
                }
            }
            .scaleEffect(hover ? 1.03 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(Rectangle())
            .onTapGesture(perform: model.openScreenshot)
            .onDrag {
                NSItemProvider(contentsOf: shot.savedURL ?? shot.url) ?? NSItemProvider()
            }
            .onHover { hover = $0 }
            .help("Click to open in Preview · drag to copy the file")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Screenshot of \(model.deviceName)")
            .task(id: shot.id) {
                // Auto-dismiss after 5 s; while hovered, wait and give 2 s after the pointer leaves.
                try? await Task.sleep(for: .seconds(5))
                while hover {
                    try? await Task.sleep(for: .seconds(2))
                }
                if !Task.isCancelled, model.screenshotPreview?.id == shot.id { model.dismissScreenshot() }
            }
    }
}

extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
