//
//  PhotoPreviews.swift
//  boringNotch
//
//  A very large picture takes seconds to read even for a screen-sized copy, so that copy is kept in Caches: the whole
//  picture is then on screen, sharp, the moment it is opened.
//

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PhotoPreviews {
    /// Pictures with fewer pixels are quick enough to read as they are.
    static let minimumPixels = 50_000_000
    private static let side = 3200

    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("app.cove.notch/PhotoPreviews", isDirectory: true)

    /// One per file as it is now: a changed file gets a new one.
    static func file(for url: URL, in folder: URL = folder) -> URL? {
        guard let version = Photo.fileVersion(url) else { return nil }
        let digest = SHA256.hash(data: Data("\(url.path)|\(version)".utf8))
        return folder.appendingPathComponent(digest.prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg")
    }

    /// Deletes the kept previews that no photo uses any more: the file changed, moved or left the library. One written at or
    /// after `since` stays, as another import may have just made it. Returns how many were deleted.
    @discardableResult
    static func prune(keeping urls: [URL], madeBefore since: Date, in folder: URL = folder) -> Int {
        let keep = Set(urls.compactMap { file(for: $0, in: folder)?.lastPathComponent })
        let key = URLResourceKey.contentModificationDateKey
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key]) else { return 0 }
        var deleted = 0
        for item in items where !keep.contains(item.lastPathComponent) {
            let modified = (try? item.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantFuture
            if modified < since, (try? FileManager.default.removeItem(at: item)) != nil { deleted += 1 }
        }
        return deleted
    }

    static func cached(_ url: URL) -> CGImage? {
        guard let file = file(for: url), let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func isLarge(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() != "gif",
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return width * height >= minimumPixels
    }

    /// The kept preview, made and saved first when there is none.
    static func make(_ url: URL) -> CGImage? {
        let destinationFile = file(for: url)
        if let ready = cached(url) { return ready }
        guard let image = PhotoThumbnails.makeThumbnail(url: url, maxPixel: side) else { return nil }
        if let file = destinationFile, file == self.file(for: url) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
                CGImageDestinationFinalize(destination)
            }
        }
        return image
    }
}
