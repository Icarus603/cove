import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Reads the text of pictures and PDFs on this Mac, for the shelf's Copy Text.
enum TextRecognizer {
    static func canRead(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .pdf) || (type.conforms(to: .image) && !type.conforms(to: .svg))
    }

    /// Blocks while it works: call it off the main thread.
    static func text(of url: URL) throws -> String {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
            guard let document = PDFDocument(url: url), !document.isLocked else { throw CocoaError(.fileReadCorruptFile) }
            return try (0..<document.pageCount).compactMap { document.page(at: $0) }
                .map { page in try autoreleasepool { try text(of: page) } }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let turned = (properties?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
        return try text(of: image, orientation: turned)
    }

    /// A page's own text when it has any; a scanned page is drawn and read.
    private static func text(of page: PDFPage) throws -> String {
        let own = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        let bounds = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let scale = min(2.5, 6000 / max(size.width, size.height, 1))
        guard let context = canvas(width: Int(size.width * scale), height: Int(size.height * scale), space: CGColorSpaceCreateDeviceRGB(), info: CGImageAlphaInfo.premultipliedLast.rawValue) else { return "" }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { return "" }
        return try text(of: image)
    }

    static func text(of image: CGImage, orientation: CGImagePropertyOrientation = .up) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        return (request.results ?? []).compactMap { line in
            guard let read = line.topCandidates(1).first?.string else { return nil }
            let text = repairNumbers(read)
            guard orientation == .up, text.first.map({ ("0"..."9").contains($0) }) == true else { return text }
            let box = VNImageRectForNormalizedRect(line.boundingBox, image.width, image.height)
            return hasMinus(before: box, in: image) ? "-" + text : text
        }.joined(separator: "\n")
    }

    // MARK: - Numbers

    /// Vision confuses the comma and the point inside long numbers: "1,210,037.935.27" is 1,210,037,935.27.
    /// Only readings that cannot be a number as they stand are changed.
    static func repairNumbers(_ line: String) -> String {
        if let cell = line.wholeMatch(of: #/([-+]?\d{1,3}),(\d{2})/#) { return "\(cell.1).\(cell.2)" }
        return line.replacing(#/\d+(?:[.,] ?\d+)+%?/#) { match -> String in
            let number = String(match.output)
            let groups = number.split { !$0.isNumber }
            if number.wholeMatch(of: #/\d{1,3}(?:[.,] ?\d{3})+[.,] ?\d{2}%?/#) != nil {
                return groups.dropLast().joined(separator: ",") + "." + groups.last! + (number.hasSuffix("%") ? "%" : "")
            }
            if number.wholeMatch(of: #/\d{1,3}(?:[.,]\d{3})*\.\d{3},\d{3}(?:[.,]\d{3})*/#) != nil {
                return groups.joined(separator: ",")
            }
            if number.wholeMatch(of: #/\d{1,3},\d{2}%/#) != nil { return number.replacing(",", with: ".") }
            return number
        }
    }

    /// Vision drops the minus sign of some numbers that stand alone, as in the cells of a table. Looks at the picture itself for a
    /// short bar at mid-height just before the first digit. `box` has its origin at the bottom left, as Vision's boxes do.
    static func hasMinus(before box: CGRect, in image: CGImage) -> Bool {
        let height = box.height
        guard height >= 8 else { return false }
        let area = CGRect(x: box.minX - height * 1.2, y: CGFloat(image.height) - box.maxY, width: height * 2, height: height)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !area.isEmpty, let crop = image.cropping(to: area),
              let context = canvas(width: crop.width, height: crop.height, space: CGColorSpaceCreateDeviceGray(), info: CGImageAlphaInfo.none.rawValue) else { return false }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        guard let data = context.data else { return false }
        let width = crop.width, rows = crop.height, stride = context.bytesPerRow
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        func value(_ x: Int, _ y: Int) -> Int { Int(pixels[y * stride + x]) }

        var counts = [Int](repeating: 0, count: 256)
        for y in 0..<rows { for x in 0..<width { counts[value(x, y)] += 1 } }
        let ground = counts.indices.max { counts[$0] < counts[$1] }!
        let contrast = counts.indices.filter { counts[$0] > 0 }.map { abs($0 - ground) }.max() ?? 0
        guard contrast > 40 else { return false }

        enum Column { case empty, bar, other }
        let columns: [Column] = (0..<width).map { x in
            let ink = (0..<rows).filter { abs(value(x, $0) - ground) * 5 > contrast * 2 }
            guard let top = ink.first, let bottom = ink.last else { return .empty }
            let middle = Double(top + bottom) / 2 / Double(rows)
            return Double(bottom - top + 1) <= max(2, Double(rows) * 0.2) && (0.35...0.7).contains(middle) ? .bar : .other
        }
        // From the left: blank, the bar, a small gap, then the digit.
        var start = 0
        while start < width {
            guard columns[start] == .bar else { start += 1; continue }
            var end = start
            while end < width, columns[end] == .bar { end += 1 }
            var digit = end
            while digit < width, columns[digit] == .empty { digit += 1 }
            var body = digit
            while body < width, columns[body] == .bar { body += 1 }   // the left tip of a 4 is as flat as a bar
            // In small print the bar runs into the left tip of a 4, which by itself is far shorter.
            if end < width, columns[end] == .other, start > 0, columns[start - 1] == .empty,
               (0.33...0.9).contains(CGFloat(end - start) / height) { return true }
            let before = columns[max(0, start - Int(height * 0.25))..<start]
            let length = CGFloat(end - start) / height, gap = CGFloat(digit - end) / height
            if !before.isEmpty, before.allSatisfy({ $0 == .empty }), (0.15...0.7).contains(length), digit > end, gap <= 0.3,
               body < width, columns[body] == .other { return true }
            start = end
        }
        return false
    }

    private static func canvas(width: Int, height: Int, space: CGColorSpace, info: UInt32) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
    }
}
