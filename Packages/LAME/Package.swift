// swift-tools-version: 5.9
import PackageDescription

// LAME 3.100 (LGPL, see Sources/LAME/COPYING), the MP3 encoder: macOS can play MP3 but not write it.
let package = Package(
    name: "LAME",
    platforms: [.macOS(.v14)],
    products: [.library(name: "LAME", targets: ["LAME"])],
    targets: [
        .target(name: "LAME", publicHeadersPath: "include", cSettings: [.define("HAVE_CONFIG_H"), .unsafeFlags(["-w"])]),
    ]
)
