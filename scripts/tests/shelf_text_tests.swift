import AppKit

// With files as arguments, prints what is read in them.
if CommandLine.arguments.count > 1 {
    for path in CommandLine.arguments.dropFirst() { print("== \(path)\n\(try TextRecognizer.text(of: URL(fileURLWithPath: path)))") }
    exit(0)
}

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print("\(ok ? "ok  " : "FAIL") \(name)")
    if !ok { failures += 1 }
}
func repaired(_ from: String, _ to: String) { check("\(from) → \(to)", TextRecognizer.repairNumbers(from) == to) }

repaired("1,210,037.935.27", "1,210,037,935.27")
repaired("1,378.931, 193.57", "1,378,931,193.57")
repaired("25.567,024", "25,567,024")
repaired("18,90%", "18.90%")
repaired("15,83", "15.83")
for same in ["1,814.27", "25,567.024", "1.234", "192.168.100.200", "2026.09.30", "10, 200, 300", "第10,11页", "3,440万", "-21.24", "5.85GW/19.79GWh"] { repaired(same, same) }

/// Draws `text` and returns the picture with the box of what follows `skipping` characters, as Vision gives it when it drops them.
func drawn(_ text: String, skipping: Int, size: CGFloat, ink: NSColor = .black, ground: NSColor = .white, font: NSFont? = nil) -> (CGImage, CGRect) {
    let font = font ?? NSFont.systemFont(ofSize: size)
    let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink])
    let skipped = NSAttributedString(string: String(text.prefix(skipping)), attributes: [.font: font]).size().width
    let context = CGContext(data: nil, width: Int(size * 12), height: Int(size * 3), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(ground.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    line.draw(at: CGPoint(x: size * 2, y: size))
    return (context.makeImage()!, CGRect(x: size * 2 + skipped, y: size + size * 0.1, width: line.size().width - skipped, height: size * 1.05))
}
func minus(_ text: String, skipping: Int, size: CGFloat, ink: NSColor = .black, ground: NSColor = .white, font: NSFont? = nil) -> Bool {
    let (image, box) = drawn(text, skipping: skipping, size: size, ink: ink, ground: ground, font: font)
    return TextRecognizer.hasMinus(before: box, in: image)
}
for size in [13, 16, 26, 40] as [CGFloat] {
    check("a dropped minus is found at \(Int(size)) pt", minus("-43.77", skipping: 1, size: size))
    check("no minus is made up at \(Int(size)) pt", !minus("43.77", skipping: 0, size: size) && !minus("+43.77", skipping: 1, size: size) && !minus("=43.77", skipping: 1, size: size))
}
check("light on dark works too", minus("-43.77", skipping: 1, size: 16, ink: .systemGreen, ground: .black))
/// Small print, where the minus runs into the 4.
func smallPrint(_ rows: [String]) -> Bool {
    let context = CGContext(data: nil, width: 30, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    for (y, row) in rows.enumerated() { for (x, mark) in row.enumerated() {
        context.setFillColor(gray: mark == "#" ? 0.1 : 1, alpha: 1)
        context.fill(CGRect(x: x, y: 15 - y, width: 1, height: 1))
    } }
    return TextRecognizer.hasMinus(before: CGRect(x: 19, y: 0, width: 11, height: 16), in: context.makeImage()!)
}
let blank = [String](repeating: String(repeating: ".", count: 30), count: 9)
check("a minus run into a 4 is found", smallPrint(blank.prefix(3) + [String](repeating: "......................##..####", count: 6) + [String](repeating: "...............###############", count: 2) + blank.prefix(5)))
check("the tip of a 4 alone is not a minus", !smallPrint(blank.prefix(3) + [String](repeating: "......................##..####", count: 6) + [String](repeating: "....................##########", count: 2) + blank.prefix(5)))
for name in ["Helvetica", "Arial", "Times New Roman", "PingFangSC-Regular", "Menlo-Regular", "Songti SC", "Verdana"] {
    guard let font = NSFont(name: name, size: 16) else { continue }
    let made = [CGFloat](stride(from: 11, through: 30, by: 1)).flatMap { size in ["43.77", "14.2", "27", "7,4"].map { ($0, size) } }
        .filter { minus($0.0, skipping: 0, size: $0.1, font: font.withSize($0.1)) }
    check("no minus is made up in \(name)", made.isEmpty)
}
check("a list's dash is not a minus", !minus("-  2026", skipping: 3, size: 16))
check("a range is not a minus", !minus("20-30", skipping: 3, size: 16))
check("pictures and PDFs are read, other files are not", ["a.PNG", "b.heic", "c.pdf"].allSatisfy { TextRecognizer.canRead(URL(fileURLWithPath: $0)) } && !["d.txt", "e.mov", "f"].contains { TextRecognizer.canRead(URL(fileURLWithPath: $0)) })
let (image, _) = drawn("Cove 2026", skipping: 0, size: 40)
check("text is read", (try? TextRecognizer.text(of: image)) == "Cove 2026")
let (chinese, _) = drawn("- 一致评级", skipping: 0, size: 40)
check("一 is not a digit that gets a minus", (try? TextRecognizer.text(of: chinese))?.contains("-一") == false)
exit(failures == 0 ? 0 : 1)
