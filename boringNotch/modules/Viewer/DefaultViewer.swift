//
//  DefaultViewer.swift
//  boringNotch
//
//  Settings → General → Opening files: makes Cove what the Finder opens pictures, videos and sound with.
//

import AppKit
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

        /// The everyday formats only: macOS asks the user to confirm each type, one dialog after another. The rarer ones Cove can
        /// open are left to the Finder's "Open With".
        fileprivate var types: [UTType] {
            let extensions: [String]
            switch self {
            case .images: extensions = ["jpg", "png", "webp", "gif", "heic", "tiff"]
            case .videos: extensions = ["mp4", "mov"]
            case .audio: extensions = ["mp3", "m4a", "wav", "flac"]
            }
            return extensions.compactMap { UTType(filenameExtension: $0) }
        }
    }

    private static func opener(of type: UTType) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: type).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static func remaining(_ group: Group) -> [UTType] {
        group.types.filter { opener(of: $0) != Bundle.main.bundleIdentifier }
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
