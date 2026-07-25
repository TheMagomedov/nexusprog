import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private struct RGBAImage {
    let width: Int
    let height: Int
    var bytes: [UInt8]
}

private enum VisualDiffError: Error, CustomStringConvertible {
    case usage
    case decode(URL)
    case context
    case encode(URL)

    var description: String {
        switch self {
        case .usage:
            return "usage: nexus-visual-diff <reference.png> <actual.png> <output-directory>"
        case let .decode(url):
            return "could not decode \(url.path)"
        case .context:
            return "could not create an RGBA bitmap context"
        case let .encode(url):
            return "could not encode \(url.path)"
        }
    }
}

private func sourceImage(at url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw VisualDiffError.decode(url) }
    return image
}

private func rasterize(_ image: CGImage, width: Int, height: Int) throws -> RGBAImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(
        data: &bytes,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else { throw VisualDiffError.context }

    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return RGBAImage(width: width, height: height, bytes: bytes)
}

private func writePNG(_ image: RGBAImage, to url: URL) throws {
    var bytes = image.bytes
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(
        data: &bytes,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: image.width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ), let cgImage = context.makeImage(),
       let destination = CGImageDestinationCreateWithURL(
           url as CFURL,
           UTType.png.identifier as CFString,
           1,
           nil
       )
    else { throw VisualDiffError.encode(url) }

    CGImageDestinationAddImage(destination, cgImage, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw VisualDiffError.encode(url)
    }
}

private func rounded(_ value: Double) -> Double {
    (value * 1_000_000).rounded() / 1_000_000
}

private func run() throws {
    guard CommandLine.arguments.count == 4 else { throw VisualDiffError.usage }
    let referenceURL = URL(fileURLWithPath: CommandLine.arguments[1])
    let actualURL = URL(fileURLWithPath: CommandLine.arguments[2])
    let outputURL = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
    try FileManager.default.createDirectory(
        at: outputURL,
        withIntermediateDirectories: true
    )

    let actualSource = try sourceImage(at: actualURL)
    let referenceSource = try sourceImage(at: referenceURL)
    let width = actualSource.width
    let height = actualSource.height
    let reference = try rasterize(referenceSource, width: width, height: height)
    let actual = try rasterize(actualSource, width: width, height: height)

    var difference = actual
    var overlay = actual
    let threshold = 8
    var differingPixels = 0
    var absoluteError = 0.0
    var squaredError = 0.0
    let pixelCount = width * height

    for pixel in 0..<pixelCount {
        let offset = pixel * 4
        var differs = false
        for channel in 0..<3 {
            let delta = abs(
                Int(reference.bytes[offset + channel])
                    - Int(actual.bytes[offset + channel])
            )
            differs = differs || delta > threshold
            absoluteError += Double(delta)
            squaredError += Double(delta * delta)
            difference.bytes[offset + channel] = UInt8(min(255, delta * 4))
            overlay.bytes[offset + channel] = UInt8(
                (Int(reference.bytes[offset + channel])
                    + Int(actual.bytes[offset + channel])) / 2
            )
        }
        difference.bytes[offset + 3] = 255
        overlay.bytes[offset + 3] = 255
        if differs { differingPixels += 1 }
    }

    let channelCount = Double(pixelCount * 3)
    let mae = absoluteError / channelCount
    let rmse = sqrt(squaredError / channelCount)
    let similarity = max(0, 1 - (rmse / 255))
    let differingRatio = Double(differingPixels) / Double(pixelCount)

    try writePNG(reference, to: outputURL.appendingPathComponent("reference.png"))
    try writePNG(actual, to: outputURL.appendingPathComponent("actual.png"))
    try writePNG(difference, to: outputURL.appendingPathComponent("diff.png"))
    try writePNG(overlay, to: outputURL.appendingPathComponent("overlay.png"))

    let report: [String: Any] = [
        "schema_version": 1,
        "reference_source": referenceURL.path,
        "actual_source": actualURL.path,
        "normalized_width": width,
        "normalized_height": height,
        "channel_threshold": threshold,
        "masked_regions": [],
        "differing_pixels": differingPixels,
        "differing_pixel_ratio": rounded(differingRatio),
        "mean_absolute_error": rounded(mae),
        "root_mean_square_error": rounded(rmse),
        "perceptual_similarity_proxy": rounded(similarity),
        "parity_status": "VISUAL_REVIEW_REQUIRED",
    ]
    let data = try JSONSerialization.data(
        withJSONObject: report,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    try data.write(to: outputURL.appendingPathComponent("report.json"), options: .atomic)
    print(String(data: data, encoding: .utf8) ?? "")
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(2)
}
