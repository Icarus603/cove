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
    private static func file(for url: URL) -> URL? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = values[.size] as? Int, let modified = values[.modificationDate] as? Date else { return nil }
        let digest = SHA256.hash(data: Data("\(url.path)|\(size)|\(modified.timeIntervalSince1970)".utf8))
        return folder.appendingPathComponent(digest.prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg")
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
        if let ready = cached(url) { return ready }
        guard let image = PhotoThumbnails.makeThumbnail(url: url, maxPixel: side) else { return nil }
        if let file = file(for: url) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
                CGImageDestinationFinalize(destination)
            }
        }
        return image
    }
}
