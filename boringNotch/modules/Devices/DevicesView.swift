//
//  DevicesView.swift
//  boringNotch
//
//  The Bluetooth tab, standing in for the Bluetooth menu in the menu bar: the on/off switch, every paired device (the connected
//  ones first, with their battery) and a click on a device connects or disconnects it.
//

import SwiftUI

struct DevicesView: View {
    @ObservedObject private var store = DevicesStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if store.accessDenied { deniedNotice }
            content
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(store.snapshot?.isOn == true ? Color.green : Color.gray).frame(width: 6, height: 6)
            Text("Bluetooth").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { BluetoothControl.openBluetoothSettings() } label: {
                Text("Bluetooth Settings…").font(.caption2).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if let snapshot = store.snapshot {
                PowerSwitch(isOn: snapshot.isOn, busy: store.powerPending) { store.setPower(!snapshot.isOn) }
            }
        }
    }

    private var deniedNotice: some View {
        Button { BluetoothControl.openPrivacySettings() } label: {
            Label("Cove has no Bluetooth access. Allow it in System Settings → Privacy & Security.", systemImage: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if let snapshot = store.snapshot {
            if !snapshot.isOn {
                message("Bluetooth is off")
            } else if snapshot.devices.isEmpty {
                message("No paired Bluetooth devices")
            } else {
                // One strip per device, top to bottom, like the menu's list; a long list scrolls.
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: DevicesLayout.rowSpacing) {
                        ForEach(snapshot.devices) { device in
                            DeviceRow(device: device, pending: store.pending[device.address], failed: store.failedAddress == device.address) {
                                store.toggle(device)
                            }
                        }
                    }
                }
            }
        } else if store.failed {
            message("Bluetooth information is unavailable")
        } else {
            Color.clear
        }
    }

    private func message(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A small switch in the style of the system's: green when on, a white knob.
private struct PowerSwitch: View {
    let isOn: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Color.green : Color.white.opacity(0.2))
                Circle().fill(Color.white).padding(2)
            }
            .frame(width: 30, height: 18)
            .opacity(busy ? 0.5 : 1)
            .animation(.smooth(duration: 0.2), value: isOn)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(Text("Bluetooth"))
        .accessibilityValue(Text(isOn ? "On" : "Off"))
    }
}

enum DevicesLayout {
    static let rowHeight: CGFloat = 40
    static let rowSpacing: CGFloat = 6
    /// The header line and the gap under it.
    static let headerHeight: CGFloat = 28
    /// Room under the last strip: the notch keeps a margin at its bottom edge, and without this the second strip was cut off.
    static let bottomInset: CGFloat = 11
}

/// One device as a strip, and the strip is the control: sapphire blue while the device is connected, the plain strip when it is not, and
/// a click on it connects or disconnects.
private struct DeviceRow: View {
    let device: BluetoothDevice
    /// `true` while connecting, `false` while disconnecting, `nil` when nothing is going on.
    let pending: Bool?
    let failed: Bool
    let onTap: () -> Void
    @State private var hovering = false

    /// 寶石藍, the sapphire (#0F52BA).
    private static let sapphire = Color(red: 15 / 255, green: 82 / 255, blue: 186 / 255)

    /// Lit while connected, and while a connection is being made; a disconnection in progress already looks plain.
    private var lit: Bool { pending ?? device.isConnected }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: device.symbol)
                    .font(.system(size: 16))
                    .foregroundStyle(lit ? .white : .gray)
                    .frame(width: 24)
                Text(device.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(lit ? Color.white : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if device.isConnected && pending == nil { batteries }
                status
            }
            .padding(.horizontal, 12)
            .frame(height: DevicesLayout.rowHeight)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(lit ? Self.sapphire.opacity(hovering ? 0.85 : 1) : Color.white.opacity(hovering ? 0.12 : 0.07)))
            .animation(.smooth(duration: 0.2), value: lit)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(pending != nil)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(device.isConnected ? .isSelected : [])
    }

    /// What is happening, or what went wrong. Nothing when all is quiet: the colour says whether it is connected.
    @ViewBuilder
    private var status: some View {
        if let pending {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(pending ? "Connecting…" : "Disconnecting…")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(lit ? Color.white : Color.secondary)
        } else if failed {
            Text(device.isConnected ? "Couldn't disconnect" : "Couldn't connect")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.red)
        }
    }

    @ViewBuilder
    private var batteries: some View {
        if device.left != nil || device.right != nil || device.chargingCase != nil {
            // Earbuds: each bud and the case side by side.
            HStack(spacing: 8) {
                if let left = device.left { level("L", left, bar: false) }
                if let right = device.right { level("R", right, bar: false) }
                if let chargingCase = device.chargingCase { level(nil, chargingCase, bar: false) }
            }
        } else if let main = device.main {
            level(nil, main, bar: true)
        }
    }

    /// A thin bar and the percentage, in white on the blue strip. Red at 20% and below.
    private func level(_ label: String?, _ percent: Int, bar: Bool) -> some View {
        HStack(spacing: 5) {
            if let label {
                Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            } else if device.left != nil || device.right != nil {
                Image(systemName: "airpods.chargingcase.fill").font(.system(size: 9)).foregroundStyle(.white.opacity(0.7))
            }
            if bar {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(percent <= 20 ? Color.red : Color.white)
                            .frame(width: geo.size.width * CGFloat(percent) / 100)
                    }
                }
                .frame(width: 56, height: 4)
            }
            Text("\(percent)%")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(percent <= 20 ? Color.red : Color.white.opacity(0.85))
        }
    }
}
