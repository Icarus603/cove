//
//  ViewerFiles.swift
//  boringNotch
//
//  Which files the viewer opens, and which others in the same folder the arrows go on to. Knows nothing of windows, so
//  scripts/test-viewer.sh can check it on its own.
//

import Foundation
import UniformTypeIdentifiers

enum ViewerKind: Equatable {
    case image, video, audio

    /// What the arrows stay among: pictures and videos of a folder are looked through together, sound on its own.
    var isVisual: Bool { self != .audio }
}

enum ViewerFiles {
    /// By name, not by content: a folder of thousands is sorted through without opening a file.
    static func kind(of url: URL) -> ViewerKind? {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        // The system says "video" to TypeScript sources.
        if ext == "ts" || ext == "mts" { return nil }
        if images.contains(ext) { return .image }
        if videos.contains(ext) { return .video }
        if audio.contains(ext) { return .audio }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .rawImage) { return .image }
        return nil
    }

    /// The same for one file that was asked for by name: here the type of the file itself has a say too.
    static func kind(opening url: URL) -> ViewerKind? {
        if let kind = kind(of: url) { return kind }
        guard let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType else { return nil }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .audiovisualContent) { return .video }
        return nil
    }

    static let images: Set<String> = ["jpg", "jpeg", "jpe", "png", "heic", "heif", "hif", "heics", "avci", "avif", "webp", "gif", "tif", "tiff", "bmp",
                                      "dib", "ico", "icns", "jp2", "j2k", "jpx", "jxl", "psd", "svg", "exr", "hdr", "tga", "dds", "pbm", "pgm", "ppm", "dng"]
    static let videos: Set<String> = ["mp4", "m4v", "mov", "qt", "avi", "mpg", "mpeg", "m2v", "m2ts", "3gp", "3g2", "dv"]
    static let audio: Set<String> = ["mp3", "m4a", "m4b", "m4r", "aac", "flac", "wav", "wave", "aif", "aiff", "aifc", "caf", "ogg", "oga", "opus", "ac3",
                                     "eac3", "amr", "au", "snd", "mp2", "w64"]

    /// The files the arrows go through when `url` is opened by itself: the folder's others of the same sort, in the Finder's name
    /// order. The file itself is always among them. Reads the folder, so not for the main thread.
    static func neighbours(of url: URL, kind: ViewerKind) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var files = found.filter { self.kind(of: $0)?.isVisual == kind.isVisual }
        if !files.contains(where: { $0.lastPathComponent == url.lastPathComponent }) { files.append(url) }
        return files.map { $0.lastPathComponent == url.lastPathComponent ? url : $0 }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Whether reading the file would first fetch it from iCloud.
    static func isInCloudOnly(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return values?.isUbiquitousItem == true && values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// The window's content for a picture of `picture` points: its shape and no larger than it is, inside `available`, never
    /// under `minimum`.
    static func windowSize(for picture: CGSize, available: CGSize, minimum: CGSize) -> CGSize {
        guard picture.width > 0, picture.height > 0 else { return minimum }
        let scale = min(1, available.width / picture.width, available.height / picture.height)
        return CGSize(width: max((picture.width * scale).rounded(), minimum.width), height: max((picture.height * scale).rounded(), minimum.height))
    }
}
