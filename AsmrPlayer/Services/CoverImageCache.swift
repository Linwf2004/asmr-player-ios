import SwiftUI
import UIKit
import ImageIO
import CryptoKit

/// Two-level cover cache: NSCache in memory + files in Caches on disk.
/// Downloads ask Bilibili's CDN for a display-sized rendition
/// (`@288w_180h_1c.jpg`) and decode downsampled via ImageIO, so list
/// scrolling never re-downloads or decodes full-size covers.
final class CoverImageCache: @unchecked Sendable {
    static let shared = CoverImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let diskDir: URL
    private let session: URLSession
    private var writesSinceTrim = 0

    private init() {
        memory.totalCostLimit = 64 * 1024 * 1024
        memory.countLimit = 400
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDir = caches.appendingPathComponent("CoverImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    /// Synchronous memory hit for first-frame rendering (no placeholder flash).
    func cachedImage(url: URL, maxPixel: Int) -> UIImage? {
        memory.object(forKey: key(url: url, maxPixel: maxPixel) as NSString)
    }

    func image(url: URL, maxPixel: Int) async -> UIImage? {
        let key = key(url: url, maxPixel: maxPixel)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        lock.lock()
        if let task = inFlight[key] {
            lock.unlock()
            return await task.value
        }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.load(url: url, maxPixel: maxPixel, key: key)
        }
        inFlight[key] = task
        lock.unlock()
        let result = await task.value
        lock.lock()
        inFlight[key] = nil
        lock.unlock()
        return result
    }

    private func load(url: URL, maxPixel: Int, key: String) async -> UIImage? {
        let file = diskDir.appendingPathComponent(key)
        if let data = try? Data(contentsOf: file),
           let image = Self.downsample(data: data, maxPixel: maxPixel) {
            store(image, key: key)
            return image
        }
        var request = URLRequest(url: Self.sizedURL(url, maxPixel: maxPixel))
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue(BilibiliService.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = Self.downsample(data: data, maxPixel: maxPixel) else {
            return nil
        }
        store(image, key: key)
        // Persist the (already small) rendition off the caller's path.
        Task.detached(priority: .utility) { [diskDir] in
            try? data.write(to: diskDir.appendingPathComponent(key), options: .atomic)
        }
        maybeTrimDisk()
        return image
    }

    private func store(_ image: UIImage, key: String) {
        let cost = Int(image.size.width * image.size.height * 4)
        memory.setObject(image, forKey: key as NSString, cost: cost)
    }

    private func key(url: URL, maxPixel: Int) -> String {
        let digest = SHA256.hash(data: Data("\(url.absoluteString)|\(maxPixel)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Ask hdslb for a rendition close to the display size instead of the
    /// original (often 1000px+) cover.
    private static func sizedURL(_ url: URL, maxPixel: Int) -> URL {
        guard let host = url.host, host.contains("hdslb.com"),
              !url.absoluteString.contains("@") else { return url }
        let w = maxPixel
        let h = max(1, maxPixel * 5 / 8)
        return URL(string: url.absoluteString + "@\(w)w_\(h)h_1c.jpg") ?? url
    }

    private static func downsample(data: Data, maxPixel: Int) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    /// Keep the disk cache under ~200 MB, deleting oldest files first.
    private func maybeTrimDisk() {
        lock.lock()
        writesSinceTrim += 1
        let shouldTrim = writesSinceTrim >= 50
        if shouldTrim { writesSinceTrim = 0 }
        lock.unlock()
        guard shouldTrim else { return }
        let dir = diskDir
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
            var entries: [(url: URL, size: Int, date: Date)] = files.compactMap { file in
                guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
                return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
            }
            var total = entries.reduce(0) { $0 + $1.size }
            let limit = 200 * 1024 * 1024
            guard total > limit else { return }
            entries.sort { $0.date < $1.date }
            for entry in entries {
                if total <= limit * 3 / 4 { break }
                try? fm.removeItem(at: entry.url)
                total -= entry.size
            }
        }
    }
}

/// AsyncImage replacement backed by CoverImageCache. `maxPixel` should be
/// roughly display points × 3 (list cover 96pt → 288).
struct CachedCoverImage: View {
    let url: URL?
    var maxPixel: Int = 288
    var placeholderIcon: String = "moon.zzz.fill"

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.primary.opacity(0.08)
                    Image(systemName: placeholderIcon)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: url?.absoluteString) {
            guard let url else { image = nil; return }
            if let hit = CoverImageCache.shared.cachedImage(url: url, maxPixel: maxPixel) {
                image = hit
                return
            }
            image = nil
            let loaded = await CoverImageCache.shared.image(url: url, maxPixel: maxPixel)
            // .task(id:) cancels on reuse; only apply if still this URL.
            if !Task.isCancelled {
                image = loaded
            }
        }
    }
}
