//
//  SettingsShortcuts.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import KeyboardShortcuts
import SwiftUI

struct Shortcuts: View {
    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Toggle Sneak Peek:", name: .toggleSneakPeek)
            } header: {
                Text("Media")
            } footer: {
                Text(
                    "Sneak Peek shows the media title and artist under the notch for a few seconds."
                )
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
            }
            Section {
                KeyboardShortcuts.Recorder("Toggle Notch Open:", name: .toggleNotchOpen)
            } header: {
                Text("Notch")
            } footer: {
                Text("When the notch is focused (opened by shortcut or clicked), press Esc to close, ⌘1–⌘9 and ⌘0 or ⌘[ / ⌘] to switch tabs, and Space / F / arrow keys to control video.")
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Section {
                KeyboardShortcuts.Recorder("Open the Record tab:", name: .recorderOpen)
                KeyboardShortcuts.Recorder("Record system audio:", name: .recorderSystemAudio)
                KeyboardShortcuts.Recorder("Record this screen:", name: .recorderScreen)
                KeyboardShortcuts.Recorder("Record the front window:", name: .recorderWindow)
                KeyboardShortcuts.Recorder("Record an area:", name: .recorderArea)
                KeyboardShortcuts.Recorder("Pause or resume:", name: .recorderPause)
                KeyboardShortcuts.Recorder("Stop:", name: .recorderStop)
                KeyboardShortcuts.Recorder("Save this frame:", name: .recorderSaveFrame)
                KeyboardShortcuts.Recorder("Magnifier:", name: .recorderMagnifier)
            } header: {
                Text("Record")
            }
        }
        .accentColor(.effectiveAccent)
    }
}
