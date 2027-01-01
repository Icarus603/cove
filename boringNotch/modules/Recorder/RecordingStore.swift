//
//  RecordingStore.swift
//  boringNotch
//
//  Where recordings are kept while they are made, and how a finished one gets to the shelf or to the folder the user chose.
//

import AppKit
import CoreImage
import Defaults

enum RecordingStore {
    /// Lies beside a working file until it is finished.
    struct Note: Codable, Sendable {
        var name: String
        var plan: RecordingPlan
        var bitRate: Int
        var process: Int32
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Cove/Recordings", isDirectory: true)
    }

    private static func noteURL(_ working: URL) -> URL { working.appendingPathExtension("json") }

    static func note(_ note: Note, for working: URL) {
        try? JSONEncoder().encode(note).write(to: noteURL(working))
    }

    static func forget(_ working: URL) {
        try? FileManager.default.removeItem(at: working)
        try? FileManager.default.removeItem(at: noteURL(working))
    }

    /// Makes the finished file, puts it where it belongs and tidies up. The working file stays if anything goes wrong.
    static func finish(_ working: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let note = try JSONDecoder().decode(Note.self, from: Data(contentsOf: noteURL(working)))
        // In a folder of its own, so that nothing half-written carries the finished name where the shelf is watching.
        let desk = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: desk, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: desk) }
        let made = desk.appendingPathComponent(note.name).appendingPathExtension(note.plan.finalExtension)
        try await RecordingFinisher.finish(working, plan: note.plan, bitRate: note.bitRate, to: made, progress: progress)
        let url = try await MainActor.run { try place(made) }
        forget(working)
        return url
    }

    /// Moves a finished file to its destination and shelves it.
    @MainActor
    static func deliver(_ file: URL) -> URL? { try? place(file) }

    @MainActor
    private static func place(_ file: URL) throws -> URL {
        let chosen = Defaults[.recorderFolder]
        var isFolder: ObjCBool = false
        let usesChosen = !chosen.isEmpty && FileManager.default.fileExists(atPath: chosen, isDirectory: &isFolder) && isFolder.boolValue
        let destination = usesChosen ? URL(fileURLWithPath: chosen, isDirectory: true) : ScreenshotLocation.managedFolder
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let name = RecorderMath.freeName(file.deletingPathExtension().lastPathComponent, extension: file.pathExtension) {
            FileManager.default.fileExists(atPath: destination.appendingPathComponent($0).path)
        }
        let url = destination.appendingPathComponent(name)
        try FileManager.default.moveItem(at: file, to: url)
        ScreenshotShelfWatcher.shared.shelve(url)
        return url
    }

    static func savePNG(_ frame: CVPixelBuffer, name: String) -> URL? {
        let image = CIImage(cvPixelBuffer: frame)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name).appendingPathExtension("png")
        let isHDR = CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        let space = CGColorSpace(name: isHDR ? CGColorSpace.itur_2100_PQ : CGColorSpace.sRGB)!
        do {
            try CIContext().writePNGRepresentation(of: image, to: url, format: isHDR ? .RGBA16 : .RGBA8, colorSpace: space)
            return url
        } catch {
            Log.error("recorder: could not save the frame: \(error.localizedDescription)")
            return nil
        }
    }

    /// After a restart the number may belong to any other program.
    private static func isCove(_ process: Int32) -> Bool {
        NSRunningApplication(processIdentifier: process)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// Recordings a crash or a power cut left behind are finished and shelved. One that belongs to another running Cove is not touched.
    static func recover() async {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for note in files where note.pathExtension == "json" {
            let working = note.deletingPathExtension()
            guard let saved = try? JSONDecoder().decode(Note.self, from: Data(contentsOf: note)),
                  saved.process == getpid() || !isCove(saved.process) else { continue }
            guard FileManager.default.fileExists(atPath: working.path) else { forget(working); continue }
            do {
                let url = try await finish(working)
                Log.notice("recorder: recovered \(url.lastPathComponent)")
            } catch {
                Log.error("recorder: cannot recover \(working.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }
}
