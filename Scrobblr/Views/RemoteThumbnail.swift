//
//  RemoteThumbnail.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/4/26.
//

import SwiftUI
import ImageIO
import CoreImage

nonisolated final class Thumbnails: @unchecked Sendable {
    static let shared = Thumbnails()
    // shrunk and blurred once off the main thread, so the backdrop never blurs live
    static let backdrops = Thumbnails(process: blurred)

    // ponytail: keyed by url only, each instance serves one size; add the size to the key if that changes
    private let cache = NSCache<NSURL, CGImage>()
    private let process: @Sendable (CGImage) -> CGImage?
    private static let context = CIContext()

    init(process: @escaping @Sendable (CGImage) -> CGImage? = { $0 }) {
        self.process = process
    }

    func cached(_ url: URL) -> CGImage? {
        cache.object(forKey: url as NSURL)
    }

    @concurrent func load(_ url: URL, maxPixel: Int) async -> CGImage? {
        if let hit = cached(url) { return hit }
        // last.fm's cdn sometimes 404s a size it hasn't served yet and has it moments later
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(attempt)) }
            guard !Task.isCancelled else { return nil }
            // a cached 404 would come back on every retry, so retries skip the cache
            let request = URLRequest(url: url, cachePolicy: attempt > 0 ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy)
            if let (data, _) = try? await URLSession.shared.data(for: request), let image = Self.downsample(data, maxPixel: maxPixel).flatMap(process) {
                cache.setObject(image, forKey: url as NSURL)
                return image
            }
        }
        return nil
    }

    // sigma scaled to the image so it matches the old 120pt blur over a full-screen cover
    static func blurred(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: Double(image.width) * 0.14).cropped(to: input.extent)
        return context.createCGImage(output, from: input.extent)
    }

    static func downsample(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// loads when it appears, downloads and decodes off the main thread at thumbnail size
struct RemoteThumbnail<Placeholder: View>: View {
    let url: URL?
    let side: CGFloat
    let placeholder: Placeholder
    @State private var image: CGImage?

    init(url: URL?, side: CGFloat, @ViewBuilder placeholder: () -> Placeholder) {
        self.url = url
        self.side = side
        self.placeholder = placeholder()
        _image = State(initialValue: url.flatMap(Thumbnails.shared.cached))
    }

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }
        }
        .frame(width: side, height: side)
        .task(id: url) {
            guard let url else { image = nil; return }
            image = Thumbnails.shared.cached(url)
            // one size for every thumbnail keeps the url-keyed cache valid; covers the largest, 76pt at 3x
            if image == nil { image = await Thumbnails.shared.load(url, maxPixel: 240) }
        }
    }
}
