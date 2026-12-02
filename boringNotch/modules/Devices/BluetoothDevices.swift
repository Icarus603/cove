//
//  BluetoothDevices.swift
//  boringNotch
//
//  What the Bluetooth tab shows, and how it is read from `system_profiler SPBluetoothDataType -json`. Foundation only, so
//  scripts/test-bluetooth.sh can compile it on its own.
//

import Foundation

struct BluetoothDevice: Equatable, Identifiable {
    enum Kind: Equatable { case headphones, keyboard, mouse, trackpad, gamepad, speaker, phone, computer, watch, other }

    let address: String
    let name: String
    let kind: Kind
    let isConnected: Bool
    /// Battery percentages, when the device reports them. Earbuds report each bud and the case separately.
    var main: Int?
    var left: Int?
    var right: Int?
    var chargingCase: Int?

    var id: String { address }

    /// The lowest level that matters for a warning: the case is allowed to be empty, a bud or the device itself is not.
    var lowestBattery: Int? { [main, left, right].compactMap { $0 }.min() }
    var hasBattery: Bool { main != nil || left != nil || right != nil || chargingCase != nil }

    var symbol: String {
        switch kind {
        case .headphones: return "headphones"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .gamepad: return "gamecontroller"
        case .speaker: return "hifispeaker"
        case .phone: return "iphone"
        case .computer: return "laptopcomputer"
        case .watch: return "applewatch"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
}

/// What the system's power sources say about one accessory: one battery, or the parts of earbuds.
struct AccessoryBattery: Equatable {
    var single: Int?, left: Int?, right: Int?, chargingCase: Int?

    /// `part` is the source's "Part Identifier": Single, Left, Right or Case. Levels outside 0…100 are no reading.
    mutating func set(part: String?, level: Int) {
        guard (0...100).contains(level) else { return }
        switch (part ?? "single").lowercased() {
        case let p where p.hasPrefix("left"): left = level
        case let p where p.hasPrefix("right"): right = level
        case let p where p.hasPrefix("case"): chargingCase = level
        default: single = level
        }
    }
}

struct BluetoothSnapshot: Equatable {
    var isOn: Bool
    var devices: [BluetoothDevice]

    /// Battery levels the system's power sources list for accessories, by lowercase device name: what the Bluetooth menu shows.
    /// They are fresher than system_profiler's (a headset's charge there can be missing or hours old), so they win. A device with one
    /// battery gets it as its own level; earbuds report each bud and the case as parts, which replace theirs.
    func applying(accessoryBatteries: [String: AccessoryBattery]) -> BluetoothSnapshot {
        var copy = self
        for index in copy.devices.indices where copy.devices[index].isConnected {
            guard let reading = accessoryBatteries[copy.devices[index].name.lowercased()] else { continue }
            if let left = reading.left { copy.devices[index].left = left }
            if let right = reading.right { copy.devices[index].right = right }
            if let chargingCase = reading.chargingCase { copy.devices[index].chargingCase = chargingCase }
            if let single = reading.single, copy.devices[index].left == nil, copy.devices[index].right == nil { copy.devices[index].main = single }
        }
        return copy
    }

    var connected: [BluetoothDevice] { devices.filter(\.isConnected) }
    var notConnected: [BluetoothDevice] { devices.filter { !$0.isConnected } }
}

enum BluetoothAddress {
    /// "00:A4:1C:68:16:FB" (system_profiler) → "00-A4-1C-68-16-FB", the spelling IOBluetoothDevice(addressString:) takes.
    static func dashed(_ address: String) -> String { address.replacingOccurrences(of: ":", with: "-").uppercased() }
}

enum BluetoothParser {
    /// `nil` when the data is not what system_profiler writes; an empty snapshot when there is simply nothing paired.
    static func parse(_ data: Data) -> BluetoothSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]], let section = sections.first else { return nil }
        let controller = section["controller_properties"] as? [String: Any]
        let isOn = (controller?["controller_state"] as? String) == "attrib_on"
        var devices = entries(section["device_connected"], connected: true) + entries(section["device_not_connected"], connected: false)
        // Connected first, then by name, so the order does not jump around between refreshes.
        devices.sort { a, b in
            a.isConnected != b.isConnected ? a.isConnected
                : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        return BluetoothSnapshot(isOn: isOn, devices: devices)
    }

    private static func entries(_ value: Any?, connected: Bool) -> [BluetoothDevice] {
        guard let groups = value as? [[String: Any]] else { return [] }
        return groups.flatMap { group in
            group.compactMap { name, raw -> BluetoothDevice? in
                guard let info = raw as? [String: Any] else { return nil }
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                var device = BluetoothDevice(address: (info["device_address"] as? String) ?? trimmed, name: trimmed,
                                             kind: kind(of: info["device_minorType"] as? String), isConnected: connected)
                if connected {
                    device.main = percent(info["device_batteryLevelMain"])
                    device.left = percent(info["device_batteryLevelLeft"])
                    device.right = percent(info["device_batteryLevelRight"])
                    device.chargingCase = percent(info["device_batteryLevelCase"])
                }
                return device
            }
        }
    }

    /// "85%" → 85. Anything else, or a value outside 0…100, is no reading.
    static func percent(_ value: Any?) -> Int? {
        guard let text = value as? String else { return nil }
        let digits = text.trimmingCharacters(in: CharacterSet(charactersIn: "% ").union(.whitespacesAndNewlines))
        guard let number = Int(digits), (0...100).contains(number) else { return nil }
        return number
    }

    static func kind(of minorType: String?) -> BluetoothDevice.Kind {
        let type = (minorType ?? "").lowercased()
        if type.contains("headset") || type.contains("headphone") || type.contains("earbud") { return .headphones }
        if type.contains("keyboard") { return .keyboard }
        if type.contains("trackpad") { return .trackpad }
        if type.contains("mouse") { return .mouse }
        if type.contains("gamepad") || type.contains("joystick") || type.contains("controller") { return .gamepad }
        if type.contains("speaker") { return .speaker }
        if type.contains("phone") { return .phone }
        if type.contains("computer") || type.contains("laptop") || type.contains("desktop") { return .computer }
        if type.contains("watch") || type.contains("wearable") { return .watch }
        return .other
    }
}
