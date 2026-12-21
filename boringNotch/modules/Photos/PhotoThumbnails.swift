//
//  PhotoThumbnails.swift
//  boringNotch
//
//  Small pictures for the grid. Made the first time a photo is shown (not when it is added, so adding stays quick), kept
//  on disk so they are never made twice, and in memory while in use. At most a few are made at once.
//

import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Lets only a few jobs run at a time.
private actor Gate {
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func enter() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
}

final class PhotoThumbnails: @unchecked Sendable {
    /// The short side, in pixels. Cells show the picture cropped to a square, so it is the short side that has to fill a 180 pt cell on a
    /// retina display; a long panorama or scroll gets a long side to match (up to `longestSide`).
    static let maxPixel = 360
    static let longestSide = 8192

    private let directory: URL
    private final class Entry {
        let version: String
        let image: NSImage
        init(_ version: String, _ image: NSImage) { self.version = version; self.image = image }
    }
    private let memory = NSCache<NSNumber, Entry>()
    private let gate = Gate(limit: 4)

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.countLimit = 1500
        memory.totalCostLimit = 160 * 1024 * 1024
    }

    private func file(for id: Int64) -> URL {
        directory.appendingPathComponent("\(id % 256)", isDirectory: true).appendingPathComponent("\(id).jpg")
    }

    /// What a decoded picture holds in memory, in bytes, so the cache is held to a size and not only a count.
    private static func cost(_ image: NSImage) -> Int {
        let rep = image.representations.first
        return max((rep?.pixelsWide ?? Int(image.size.width)) * (rep?.pixelsHigh ?? Int(image.size.height)) * 4, 1)
    }

    func cached(_ id: Int64, version: String) -> NSImage? {
        guard let entry = memory.object(forKey: NSNumber(value: id)), entry.version == version else { return nil }
        return entry.image
    }

    /// The thumbnail of a photo: from memory, from disk, or made now. nil when the file cannot be read.
    func thumbnail(id: Int64, url: URL, version: String) async -> NSImage? {
        if let image = cached(id, version: version) { return image }
        await gate.enter()
        defer { Task { await gate.leave() } }
        if Task.isCancelled { return nil }
        let path = file(for: id)
        let key = Data(("v2|" + version + "\n").utf8)
        if let data = try? Data(contentsOf: path), data.starts(with: key),
           let image = NSImage(data: data.dropFirst(key.count)) {
            memory.setObject(Entry(version, image), forKey: NSNumber(value: id), cost: Self.cost(image))
            return image
        }
        guard let image = Self.makeThumbnail(url: url, maxPixel: Self.maxPixel, fillingSquare: true) else { return nil }
        try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let jpeg = NSMutableData()
        if let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                try? (key + (jpeg as Data)).write(to: path, options: .atomic)
            }
        }
        let result = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        memory.setObject(Entry(version, result), forKey: NSNumber(value: id), cost: Self.cost(result))
        return result
    }

    /// Decodes a scaled-down copy straight from the file, with the orientation applied.
    /// With `fillingSquare`, `maxPixel` is the short side instead: a wide or tall picture is decoded larger so a square crop stays sharp.
    static func makeThumbnail(url: URL, maxPixel: Int, fillingSquare: Bool = false) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        var maxPixel = maxPixel
        if fillingSquare,
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, min(w, h) > 0 {
            let ratio = max(w, h) / min(w, h)
            maxPixel = min(Self.longestSide, max(maxPixel, Int((Double(maxPixel) * ratio).rounded(.up))))
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }

    func remove(_ ids: [Int64]) {
        for id in ids {
            memory.removeObject(forKey: NSNumber(value: id))
            try? FileManager.default.removeItem(at: file(for: id))
        }
    }

    /// Disk space the thumbnails take.
    func diskSize() -> Int64 {
        var total: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        while let url = enumerator?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }

    /// Lets the ones in memory go; those on disk stay.
    func releaseMemory() {
        memory.removeAllObjects()
    }

    /// Throws them all away; they are made again when needed.
    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
