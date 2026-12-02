import Foundation
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") { if !ok { failures += 1 }; print(ok ? "ok  " : "FAIL", name, detail) }

// Shaped like what system_profiler writes on a real Mac (names and addresses made up).
let sample = """
{"SPBluetoothDataType":[{
 "controller_properties":{"controller_state":"attrib_on"},
 "device_connected":[
  {"Zed Buds":{"device_address":"AA:00:00:00:00:01","device_minorType":"Headphones","device_batteryLevelLeft":"80%","device_batteryLevelRight":"15%","device_batteryLevelCase":"100%"}},
  {"Alpha Headset":{"device_address":"AA:00:00:00:00:02","device_minorType":"Headset","device_batteryLevelMain":"100%"}},
  {"Desk Keyboard":{"device_address":"AA:00:00:00:00:03","device_minorType":"Keyboard","device_batteryLevelMain":"N/A"}},
  {"Pointer":{"device_address":"AA:00:00:00:00:04","device_minorType":"Mouse","device_batteryLevelMain":"140%"}}
 ],
 "device_not_connected":[
  {"My Phone ":{"device_address":"AA:00:00:00:00:05","device_minorType":"Mobile Phone","device_batteryLevelMain":"50%"}},
  {"   ":{"device_address":"AA:00:00:00:00:06"}}
 ]}]}
""".data(using: .utf8)!

let snap = BluetoothParser.parse(sample)
check("parses", snap != nil)
let s = snap!
check("bluetooth on", s.isOn)
check("connected first, then by name", s.devices.map(\.name) == ["Alpha Headset", "Desk Keyboard", "Pointer", "Zed Buds", "My Phone"], "\(s.devices.map(\.name))")
check("connected / not connected split", s.connected.count == 4 && s.notConnected.count == 1)
check("blank names are dropped, trailing spaces trimmed", s.notConnected.first?.name == "My Phone")

let buds = s.devices.first { $0.name == "Zed Buds" }!
check("earbuds report each bud and the case", buds.left == 80 && buds.right == 15 && buds.chargingCase == 100 && buds.main == nil)
check("warning level is the lowest bud, not the case", buds.lowestBattery == 15)
check("single battery", s.devices.first { $0.name == "Alpha Headset" }?.main == 100)
check("N/A is no reading", s.devices.first { $0.name == "Desk Keyboard" }.map { $0.main == nil && !$0.hasBattery } == true)
check("out of range is no reading", s.devices.first { $0.name == "Pointer" }?.main == nil)
check("a disconnected device shows no battery even if one was cached", s.notConnected.first.map { $0.main == nil } == true)

check("kinds", BluetoothParser.kind(of: "Headset") == .headphones && BluetoothParser.kind(of: "Headphones") == .headphones
      && BluetoothParser.kind(of: "Keyboard") == .keyboard && BluetoothParser.kind(of: "Mouse") == .mouse
      && BluetoothParser.kind(of: "Trackpad") == .trackpad && BluetoothParser.kind(of: "Mobile Phone") == .phone
      && BluetoothParser.kind(of: "Game Controller") == .gamepad && BluetoothParser.kind(of: nil) == .other
      && BluetoothParser.kind(of: "Something New") == .other)
check("every kind has a symbol", [.headphones, .keyboard, .mouse, .trackpad, .gamepad, .speaker, .phone, .computer, .watch, .other]
      .allSatisfy { BluetoothDevice(address: "x", name: "x", kind: $0, isConnected: true).symbol.isEmpty == false })
check("percent forms", BluetoothParser.percent("85%") == 85 && BluetoothParser.percent(" 7 % ") == 7 && BluetoothParser.percent("0%") == 0
      && BluetoothParser.percent("100%") == 100 && BluetoothParser.percent("101%") == nil && BluetoothParser.percent("-3%") == nil
      && BluetoothParser.percent(nil) == nil && BluetoothParser.percent(85) == nil)

let off = #"{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_off"}}]}"#.data(using: .utf8)!
check("off with nothing paired", BluetoothParser.parse(off).map { !$0.isOn && $0.devices.isEmpty } == true)
check("not JSON", BluetoothParser.parse(Data("nope".utf8)) == nil)
check("wrong shape", BluetoothParser.parse(Data(#"{"other":1}"#.utf8)) == nil && BluetoothParser.parse(Data(#"{"SPBluetoothDataType":[]}"#.utf8)) == nil)

// Power-source readings (what the system menu shows) fill in and refresh the device's own level, never the earbuds' parts.
var pointerReading = AccessoryBattery(); pointerReading.set(part: "Single", level: 150)
let merged = s.applying(accessoryBatteries: ["alpha headset": AccessoryBattery(single: 90), "zed buds": AccessoryBattery(left: 50),
                                             "desk keyboard": AccessoryBattery(single: 64), "my phone": AccessoryBattery(single: 10), "pointer": pointerReading])
check("a fresher reading replaces the old one", merged.devices.first { $0.name == "Alpha Headset" }?.main == 90)
check("a reading fills a missing level", merged.devices.first { $0.name == "Desk Keyboard" }?.main == 64)
check("earbud parts replace only what they report", merged.devices.first { $0.name == "Zed Buds" }.map { $0.main == nil && $0.left == 50 && $0.right == 15 && $0.chargingCase == 100 } == true)
var parts = AccessoryBattery()
parts.set(part: "Left", level: 70); parts.set(part: "Right", level: 65); parts.set(part: "Case", level: 40); parts.set(part: nil, level: 99); parts.set(part: "Left", level: -4)
check("parts are told apart", parts == AccessoryBattery(single: 99, left: 70, right: 65, chargingCase: 40))
check("a single battery does not land on earbuds", s.applying(accessoryBatteries: ["zed buds": AccessoryBattery(single: 33)]).devices.first { $0.name == "Zed Buds" }?.main == nil)
check("a device that is not connected gets nothing", merged.notConnected.first?.main == nil)
check("an out-of-range reading is ignored", merged.devices.first { $0.name == "Pointer" }?.main == nil)
check("no readings changes nothing", s.applying(accessoryBatteries: [:]) == s)

check("address spelling for IOBluetooth", BluetoothAddress.dashed("00:a4:1C:68:16:fb") == "00-A4-1C-68-16-FB" && BluetoothAddress.dashed("AA-BB") == "AA-BB")

// The real machine, if there is one: whatever system_profiler says must parse.
let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler"); process.arguments = ["SPBluetoothDataType", "-json"]
let pipe = Pipe(); process.standardOutput = pipe
if (try? process.run()) != nil {
    let live = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    check("this Mac's real output parses", BluetoothParser.parse(live) != nil)
}
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
