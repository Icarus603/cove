//
//  BluetoothControl.swift
//  boringNotch
//
//  What the Bluetooth menu in the menu bar does, done from the notch: connect or disconnect a paired device, switch Bluetooth on
//  or off, and open the system's Bluetooth settings. Connecting uses IOBluetooth, which is public. Switching the radio has no
//  public call (blueutil and similar tools use the same private one), so it is looked up by name at run time: if a future macOS
//  drops it, the switch says so and sends the user to System Settings instead of failing silently.
//

import AppKit
import CoreBluetooth
import IOBluetooth

enum BluetoothControl {
    /// The user has refused Cove access to Bluetooth (System Settings → Privacy & Security → Bluetooth).
    static var accessDenied: Bool {
        let status = CBManager.authorization
        return status == .denied || status == .restricted
    }

    static func connect(address: String) async -> Bool {
        await run { $0.openConnection() == kIOReturnSuccess }(address)
    }

    static func disconnect(address: String) async -> Bool {
        await run { $0.closeConnection() == kIOReturnSuccess }(address)
    }

    /// Both calls block until the device answers (several seconds when it does not), so they run off the main thread.
    private static func run(_ action: @escaping (IOBluetoothDevice) -> Bool) -> (String) async -> Bool {
        { address in
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let device = IOBluetoothDevice(addressString: BluetoothAddress.dashed(address)) else {
                        continuation.resume(returning: false)
                        return
                    }
                    continuation.resume(returning: action(device))
                }
            }
        }
    }

    // MARK: Radio

    private typealias SetPower = @convention(c) (Int32) -> Void

    /// `false` when this macOS no longer has the call.
    static var canSwitchPower: Bool { symbol("IOBluetoothPreferenceSetControllerPowerState") != nil }

    @discardableResult
    static func setPower(_ on: Bool) -> Bool {
        guard let function = symbol("IOBluetoothPreferenceSetControllerPowerState") else { return false }
        unsafeBitCast(function, to: SetPower.self)(on ? 1 : 0)
        return true
    }

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)   // RTLD_DEFAULT
    }

    // MARK: Settings

    static func openBluetoothSettings() { open("x-apple.systempreferences:com.apple.BluetoothSettings") }
    static func openPrivacySettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") }

    private static func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
