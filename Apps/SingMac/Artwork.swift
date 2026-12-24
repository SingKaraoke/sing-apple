import AppKit
import CoreImage
import ImageIO
import SingCore
import SingDesign
import SingHost
import SwiftUI

/// Song covers, decoded once at the size they are shown. Lists load theirs off the main thread.
@MainActor
final class ArtworkCache {
    private let thumbs = NSCache<NSString, CGImage>()
    private let covers = NSCache<NSString, CGImage>()

    init() {
        thumbs.countLimit = 1500
        covers.countLimit = 12
    }

    func image(_ id: SongID?, host: HostController?) -> Image? {
        guard let id, let url = host?.artworkFiles[id] else { return nil }
        let key = url.path as NSString
        if let known = covers.object(forKey: key) { return Image(decorative: known, scale: 1) }
        guard let cg = Self.decode(url, pixels: 1000) else { return nil }
        covers.setObject(cg, forKey: key)
        return Image(decorative: cg, scale: 1)
    }

    /// The cover as a soft full-screen background, blurred once.
    func backdrop(_ id: SongID?, host: HostController) -> Image? {
        guard let id, let url = host.artworkFiles[id] else { return nil }
        let key = "\(url.path)#blur" as NSString
        if let known = covers.object(forKey: key) { return Image(decorative: known, scale: 1) }
        guard let small = Self.decode(url, pixels: 240) else { return nil }
        let input = CIImage(cgImage: small)
        guard let cg = CIContext().createCGImage(input.clampedToExtent().applyingGaussianBlur(sigma: 14), from: input.extent) else { return nil }
        covers.setObject(cg, forKey: key)
        return Image(decorative: cg, scale: 1)
    }

    func cachedThumb(_ url: URL, pixels: Int) -> CGImage? { thumbs.object(forKey: Self.key(url, pixels)) }

    func thumb(_ url: URL, pixels: Int) async -> CGImage? {
        if let known = cachedThumb(url, pixels: pixels) { return known }
        let made = await Task.detached(priority: .userInitiated) { Self.decode(url, pixels: pixels) }.value
        if let made { thumbs.setObject(made, forKey: Self.key(url, pixels)) }
        return made
    }

    private static func key(_ url: URL, _ pixels: Int) -> NSString { "\(url.path)#\(pixels)" as NSString }

    nonisolated static func decode(_ url: URL, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}

/// A square cover that shows the song's colors until its picture is ready.
struct CoverView: View {
    var song: SongSummary
    var size: CGFloat
    var radius: CGFloat = 8
    var host: HostController
    @Environment(AppModel.self) private var app
    @State private var loaded: (id: SongID, image: CGImage)?

    var body: some View {
        let url = host.artworkFiles[song.id]
        let pixels = Int(size * 2)
        let image = loaded.flatMap { $0.id == song.id ? $0.image : nil } ?? url.flatMap { app.artwork.cachedThumb($0, pixels: pixels) }
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                ArtworkPlaceholder(palette: song.paletteColors)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .task(id: url) {
            guard image == nil, let url, let made = await app.artwork.thumb(url, pixels: pixels), !Task.isCancelled else { return }
            loaded = (song.id, made)
        }
    }
}
