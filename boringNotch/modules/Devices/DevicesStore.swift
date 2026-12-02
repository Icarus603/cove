//
//  DevicesStore.swift
//  boringNotch
//
//  The Bluetooth tab's state: the devices (read once when the tab opens, then every ten seconds while it is showing, and straight
//  after every action), and what the user has asked for and is still waiting on. system_profiler answers in about 50 ms, so no live
//  connection to Bluetooth is kept just to look.
//

import CoreBluetooth
import Foundation
import IOKit.ps

@MainActor
final class DevicesStore: ObservableObject {
    static let shared = DevicesStore()

    @Published private(set) var snapshot: BluetoothSnapshot?
    /// The last read failed and there is nothing older to show.
    @Published private(set) var failed = false
    /// Devices being connected (true) or disconnected (false) right now.
    @Published private(set) var pending: [String: Bool] = [:]
    /// A device that would not connect, shown for a few seconds.
    @Published private(set) var failedAddress: String?
    @Published private(set) var powerPending = false
    @Published private(set) var accessDenied = BluetoothControl.accessDenied

    private var task: Task<Void, Never>?
    /// Kept alive only while the system's Bluetooth prompt is waiting for an answer.
    private var authorizationProbe: CBCentralManager?

    /// Someone who updates from a version without this tab never went through the onboarding page that asks. Opening the tab asks
    /// then, once: CoreBluetooth shows the system's prompt as soon as a manager is created while nothing has been decided yet.
    private func requestAccessIfNeeded() {
        guard CBManager.authorization == .notDetermined, authorizationProbe == nil else { return }
        authorizationProbe = CBCentralManager(delegate: nil, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func start() {
        requestAccessIfNeeded()
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func refresh() async {
        let result = await Self.read()
        guard !Task.isCancelled else { return }
        accessDenied = BluetoothControl.accessDenied
        if CBManager.authorization != .notDetermined { authorizationProbe = nil }
        if let result { snapshot = result; failed = false } else if snapshot == nil { failed = true }
    }

    // MARK: Actions

    /// Connects a device that is not connected, disconnects one that is: what clicking it in the menu bar does.
    func toggle(_ device: BluetoothDevice) {
        guard pending[device.address] == nil, snapshot?.isOn == true else { return }
        let connecting = !device.isConnected
        pending[device.address] = connecting
        Task {
            let succeeded = connecting ? await BluetoothControl.connect(address: device.address)
                                       : await BluetoothControl.disconnect(address: device.address)
            try? await Task.sleep(for: .seconds(1))   // the system lists the change a moment after it happens
            await refresh()
            pending[device.address] = nil
            accessDenied = BluetoothControl.accessDenied
            guard !succeeded else { return }
            failedAddress = device.address
            try? await Task.sleep(for: .seconds(4))
            if failedAddress == device.address { failedAddress = nil }
        }
    }

    func setPower(_ on: Bool) {
        guard !powerPending else { return }
        guard BluetoothControl.setPower(on) else { BluetoothControl.openBluetoothSettings(); return }
        powerPending = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))   // the radio takes a moment to come up or go down
            await refresh()
            powerPending = false
        }
    }

    // MARK: Reading

    private typealias CopyByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?

    /// The accessories among the system's power sources, by lowercase name. Bluetooth devices are listed there with their charge,
    /// which is where the system's own menu gets it. The plain public call (IOPSCopyPowerSourcesInfo) leaves them out; the one
    /// that `pmset -g accps` uses, with type 4 for accessories, is not in the public headers, so it is looked up by name and the
    /// list is simply empty if a future macOS drops it.
    nonisolated static func accessoryBatteries() -> [String: AccessoryBattery] {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType"),   // RTLD_DEFAULT
              let info = unsafeBitCast(symbol, to: CopyByType.self)(4)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return [:] }
        var result: [String: AccessoryBattery] = [:]
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let name = description[kIOPSNameKey] as? String,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            result[key, default: AccessoryBattery()].set(part: description["Part Identifier"] as? String, level: min(max(current * 100 / maximum, 0), 100))
        }
        return result
    }

    nonisolated private static func read() async -> BluetoothSnapshot? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
                process.arguments = ["SPBluetoothDataType", "-json"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { continuation.resume(returning: nil); return }
                // A hung system_profiler must not hold the read forever.
                let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: watchdog)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()
                let snapshot = process.terminationStatus == 0 ? BluetoothParser.parse(data) : nil
                continuation.resume(returning: snapshot?.applying(accessoryBatteries: accessoryBatteries()))
            }
        }
    }
}
