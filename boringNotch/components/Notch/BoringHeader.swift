//
//  BoringHeader.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Defaults
import SwiftUI

struct BoringHeader: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @StateObject var tvm = ShelfStateViewModel.shared
    /// Same as the tab bar's, so a button right of the notch is as wide and as far from the next as one on the left.
    @State private var tabPadding: CGFloat = TabButton.roomiestPadding
    var body: some View {
        HStack(spacing: 0) {
            HStack {
                if !tvm.isEmpty || coordinator.alwaysShowTabs {
                    TabSelectionView()
                } else if vm.notchState == .open {
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)

            if vm.notchState == .open {
                Rectangle()
                    .fill(NSScreen.screen(withUUID: coordinator.selectedScreenUUID)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear)
                    .frame(width: vm.closedNotchSize.width)
                    .mask {
                        NotchShape()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(vm.animation) {
                            AppDelegate.current?.closeNotchEverywhere()
                        }
                    }
            }

            HStack(spacing: 0) {
                if vm.notchState == .open {
                    if isHUDType(coordinator.sneakPeek.type) && coordinator.sneakPeek.show && Defaults[.showOpenNotchHUD] {
                        OpenNotchHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        if Defaults[.settingsIconInNotch] {
                            trailingButton(label: String(localized: "Settings"), icon: "gear", selected: false) {
                                DispatchQueue.main.async {
                                    SettingsWindowController.shared.showWindow()
                                }
                            }
                        }
                        if Defaults[.showBatteryIndicator] {
                            BoringBatteryView(
                                batteryWidth: 30,
                                isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                isPluggedIn: batteryModel.isPluggedIn,
                                levelBattery: batteryModel.levelBattery,
                                maxCapacity: batteryModel.maxCapacity,
                                timeToFullCharge: batteryModel.timeToFullCharge,
                                isForNotification: false
                            )
                        }
                    }
                }
            }
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
        .onPreferenceChange(TabPaddingKey.self) { if let padding = $0 { tabPadding = padding } }
    }

    /// A button right of the notch, drawn exactly like a tab on the left: the same circle when selected, the same 26 pt height and the same
    /// spacing, so the two rows read as one bar.
    private func trailingButton(label: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        TabButton(label: label, icon: icon, selected: selected, horizontalPadding: tabPadding, onClick: action)
            .font(.body)   // the row's headline font is for the battery and the HUD; the icons keep the tab bar's size
            .frame(height: 26)
            .foregroundStyle(selected ? .white : .gray)
            .background {
                if selected {
                    Circle().fill(Color(nsColor: .secondarySystemFill))
                        .frame(width: TabButton.selectionDiameter, height: TabButton.selectionDiameter)
                }
            }
    }

    func isHUDType(_ type: SneakContentType) -> Bool {
        switch type {
        case .volume, .brightness, .backlight, .mic:
            return true
        default:
            return false
        }
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
