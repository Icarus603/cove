//
//  OnboardingView.swift
//  boringNotch
//
//  Created by Alexander on 2025-06-23.
//

import CoreBluetooth
import SwiftUI

enum OnboardingStep {
    case welcome
    case bluetoothPermission
    case calendarPermission
    case remindersPermission
    case accessibilityPermission
    case filesPermission
    case agents
    case musicPermission
    case finished
}

private let calendarService = CalendarService()

struct OnboardingView: View {
    @State var step: OnboardingStep = .welcome
    let onFinish: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        ZStack {
            switch step {
            case .welcome:
                WelcomeView {
                    withAnimation(.easeInOut(duration: 0.6)) {
                        step = .bluetoothPermission
                    }
                }
                .transition(.opacity)

            case .bluetoothPermission:
                PermissionRequestView(
                    icon: Image(systemName: "dot.radiowaves.left.and.right"),
                    title: "Enable Bluetooth Access",
                    description: "Cove can show your Bluetooth devices with their battery, and connect or disconnect them right from the notch. Access to Bluetooth is needed for this.",
                    privacyNote: "Cove only works with devices you have already paired. Nothing is sent anywhere.",
                    onAllow: {
                        Task {
                            await requestBluetoothPermission()
                            withAnimation(.easeInOut(duration: 0.6)) {
                                step = .calendarPermission
                            }
                        }
                    },
                    onSkip: {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            step = .calendarPermission
                        }
                    }
                )
                .transition(.opacity)

            case .calendarPermission:
                PermissionRequestView(
                    icon: Image(systemName: "calendar"),
                    title: "Enable Calendar Access",
                    description: "Cove can show all your upcoming events in one place. Access to your calendar is needed to display your schedule.",
                    privacyNote: "Your calendar data is only used to show your events and is never shared.",
                    onAllow: {
                        Task {
                                await requestCalendarPermission()
                                withAnimation(.easeInOut(duration: 0.6)) {
                                    step = .remindersPermission
                                }
                        }
                    },
                    onSkip: {
                            withAnimation(.easeInOut(duration: 0.6)) {
                                step = .remindersPermission
                            }
                    }
                )
                .transition(.opacity)

                case .remindersPermission:
                    PermissionRequestView(
                        icon: Image(systemName: "checklist"),
                        title: "Enable Reminders Access",
                        description: "Cove can show your scheduled reminders alongside your calendar events. Access to Reminders is needed to display your reminders.",
                        privacyNote: "Your reminders data is only used to show your reminders and is never shared.",
                        onAllow: {
                            Task {
                                await requestRemindersPermission()
                                withAnimation(.easeInOut(duration: 0.6)) {
                                    step = .accessibilityPermission
                                }
                            }
                        },
                        onSkip: {
                            withAnimation(.easeInOut(duration: 0.6)) {
                                step = .accessibilityPermission
                            }
                        }
                    )
                    .transition(.opacity)
                
            case .accessibilityPermission:
                PermissionRequestView(
                    icon: Image(systemName: "hand.raised.fill"),
                    title: "Enable Accessibility Access",
                    description: "Accessibility access is required to replace system notifications with the Cove HUD. This allows the app to intercept media and brightness events to display custom HUD overlays.",
                    privacyNote: "Accessibility access is used only to improve media and brightness notifications. No data is collected or shared.",
                    onAllow: {
                        Task {
                            await requestAccessibilityPermission()
                            withAnimation(.easeInOut(duration: 0.6)) {
                                step = .filesPermission
                            }
                        }
                    },
                    onSkip: {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            step = .filesPermission
                        }
                    }
                )
                .transition(.opacity)

            case .filesPermission:
                PermissionRequestView(
                    icon: Image(systemName: "folder.fill"),
                    title: "Enable Files & Folders Access",
                    description: "Cove's Shelf lets you drag and drop Word, Excel, PDF, ZIP, and other files from Finder. Folder access is needed to save file bookmarks and show previews.",
                    privacyNote: "Your files stay on your Mac and are only accessed when you drop them onto the Shelf.",
                    onAllow: {
                        Task {
                            await requestFilesPermission()
                            withAnimation(.easeInOut(duration: 0.6)) {
                                step = .agents
                            }
                        }
                    },
                    onSkip: {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            step = .agents
                        }
                    }
                )
                .transition(.opacity)
                
            case .agents:
                AgentsOnboardingView {
                    withAnimation(.easeInOut(duration: 0.6)) {
                        step = .musicPermission
                    }
                }
                .transition(.opacity)

            case .musicPermission:
                MusicControllerSelectionView(
                    onContinue: {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            BoringViewCoordinator.shared.firstLaunch = false
                            step = .finished
                        }
                    }
                )
                .transition(.opacity)

            case .finished:
                OnboardingFinishView(onFinish: onFinish, onOpenSettings: onOpenSettings)
            }
        }
        .frame(width: 400, height: 600)
    }

    // MARK: - Permission Request Logic

    /// Asks for Bluetooth access, which shows the system's one-time prompt, and waits for the answer so the next page does not open
    /// behind the prompt. Gives up after two minutes; the Bluetooth tab asks again, and says so, if access is still missing.
    func requestBluetoothPermission() async {
        guard CBManager.authorization == .notDetermined else { return }
        let manager = CBCentralManager(delegate: nil, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        for _ in 0..<600 where CBManager.authorization == .notDetermined {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        withExtendedLifetime(manager) {}
    }

    func requestCalendarPermission() async {
        _ = try? await calendarService.requestAccess(to: .event)
    }

    func requestRemindersPermission() async {
        _ = try? await calendarService.requestAccess(to: .reminder)
    }
    
    func requestAccessibilityPermission() async {
        await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
    }

    func requestFilesPermission() async {
        let denied = await Task.detached(priority: .userInitiated) {
            let directories: [FileManager.SearchPathDirectory] = [.desktopDirectory, .documentDirectory, .downloadsDirectory]
            var anyDenied = false
            for dir in directories {
                if let url = FileManager.default.urls(for: dir, in: .userDomainMask).first {
                    do {
                        _ = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                    } catch {
                        anyDenied = true
                    }
                }
            }
            return anyDenied
        }.value

        if denied, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            await MainActor.run {
                _ = NSWorkspace.shared.open(url)
            }
        }
    }
}
