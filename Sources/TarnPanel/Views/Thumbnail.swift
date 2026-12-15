import ImageIO
import SwiftUI

/// A still from a file, decoded off the main thread at the size it's drawn, and let go as soon
/// as it leaves the screen.
struct Thumbnail: View {
    let url: URL
    /// The longest side it's drawn at, in points.
    let side: CGFloat
    @StateObject private var loader = Loader()

    var body: some View {
        YBZ.Palette.surfaceCard
            .overlay {
                if let image = loader.image {
                    Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill)
                } else if loader.isMissing {
                    Image(systemName: "film")
                        .font(.system(size: YBZ.Size.iconMedium))
                        .foregroundStyle(YBZ.Palette.iconInactive)
                }
            }
            .clipped()
            .onAppear { loader.load(url, pixels: Int(side * 2)) }
            .onDisappear { loader.unload() }
            .onChange(of: url) { _, new in loader.load(new, pixels: Int(side * 2)) }
            .accessibilityHidden(true)
    }

    @MainActor
    final class Loader: ObservableObject {
        @Published var image: CGImage?
        @Published var isMissing = false
        private var url: URL?
        private static let queue = DispatchQueue(label: "com.ybz.tarn.thumbnails", qos: .userInitiated)

        /// Snapshots are drawn once, so their stills must be there straight away.
        static var loadsImmediately = false

        func load(_ url: URL, pixels: Int) {
            guard self.url != url else { return }
            self.url = url
            if Self.loadsImmediately {
                image = Self.decode(url, pixels: pixels)
                isMissing = image == nil
                return
            }
            Self.queue.async { [weak self] in
                let decoded = Self.decode(url, pixels: pixels)
                DispatchQueue.main.async {
                    guard let self, self.url == url else { return }
                    self.image = decoded
                    self.isMissing = decoded == nil
                }
            }
        }

        func unload() {
            url = nil
            image = nil
        }

        private nonisolated static func decode(_ url: URL, pixels: Int) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }
    }
}
