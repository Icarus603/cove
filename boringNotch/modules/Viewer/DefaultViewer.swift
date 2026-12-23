//
//  DefaultViewer.swift
//  boringNotch
//
//  Settings → General → Opening files: makes Cove what the Finder opens pictures, videos and sound with.
//

import AppKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum DefaultViewer {
    enum Group: CaseIterable, Identifiable {
        case images, videos, audio
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .images: return "Images"
            case .videos: return "Videos"
            case .audio: return "Audio"
            }
        }

        fileprivate var extensions: Set<String> {
            switch self {
            case .images: return ViewerFiles.images
            case .videos: return ViewerFiles.videos
            case .audio: return ViewerFiles.audio
            }
        }

        /// The system's own list for camera raw, one type for each maker.
        fileprivate var types: [UTType] {
            var types = Set(extensions.compactMap { UTType(filenameExtension: $0) }.filter { !$0.isDynamic })
            if self == .images {
                let readable = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }
                types.formUnion(readable.filter { $0.conforms(to: .rawImage) })
            }
            return types.sorted { $0.identifier < $1.identifier }
        }
    }

    /// Often opened in an app of the user's own (an editor, Photoshop): taken over from Preview only.
    private static let onlyFromPreview: Set<UTType> = [.svg, UTType("com.adobe.photoshop-image")].compactMap { $0 }.reduce(into: []) { $0.insert($1) }

    private static func opener(of type: UTType) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: type).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static func remaining(_ group: Group) -> [UTType] {
        group.types.filter { type in
            let current = opener(of: type)
            if current == Bundle.main.bundleIdentifier { return false }
            return !onlyFromPreview.contains(type) || current == "com.apple.Preview"
        }
    }

    static func isDefault(_ group: Group) -> Bool { remaining(group).isEmpty }

    /// Stops at the first refusal, so that a "no" to the system's question is asked once.
    static func makeDefault(_ group: Group) async throws {
        for type in remaining(group) {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
        }
    }
}

struct DefaultViewerSection: View {
    @State private var done: Set<DefaultViewer.Group> = []
    @State private var working: DefaultViewer.Group?
    @State private var problem: String?

    var body: some View {
        Section {
            ForEach(DefaultViewer.Group.allCases) { group in
                LabeledContent {
                    if done.contains(group) {
                        Text("Default").foregroundStyle(.secondary)
                    } else {
                        Button("Set as default") { set(group) }.disabled(working != nil)
                    }
                } label: { Text(group.title) }
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(Color.coveWarning) }
        } header: {
            Text("Opening files")
        } footer: {
            Text("Double-clicking a file in the Finder opens it in Cove.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: refresh)
        // The Finder's Get Info can change it meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() { done = Set(DefaultViewer.Group.allCases.filter(DefaultViewer.isDefault)) }

    private func set(_ group: DefaultViewer.Group) {
        working = group
        problem = nil
        Task {
            do { try await DefaultViewer.makeDefault(group) } catch { problem = error.localizedDescription }
            working = nil
            refresh()
        }
    }
}
