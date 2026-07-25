#!/usr/bin/env swift

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Raster {
    let width: Int
    let height: Int
    var bytes: [UInt8]
}

enum VisualDiffError: Error, CustomStringConvertible {
    case usage
    case unreadableImage(String)
    case contextCreation
    case imageCreation
    case outputCreation(String)

    var description: String {
        switch self {
        case .usage:
            return "usage: figma_visual_diff.swift <reference.png> <actual.png> <diff.png> <overlay.png> <report.json>"
        case let .unreadableImage(path):
            return "cannot decode image: \(path)"
        case .contextCreation:
            return "cannot create an sRGB bitmap context"
        case .imageCreation:
            return "cannot create an output image"
        case let .outputCreation(path):
            return "cannot write output: \(path)"
        }
    }
}

private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
private let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue
    | CGImageAlphaInfo.premultipliedLast.rawValue

func sourceImage(at path: String) throws -> CGImage {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let source = CGImageSourceCreateWithURL(url, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
        throw VisualDiffError.unreadableImage(path)
    }
    return image
}

func rasterize(_ image: CGImage, width: Int, height: Int) throws -> Raster {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(
        data: &bytes,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw VisualDiffError.contextCreation
    }
    context.interpolationQuality = .high
    context.setBlendMode(.copy)
    context.draw(
        image,
        in: CGRect(x: 0, y: 0, width: width, height: height)
    )
    return Raster(width: width, height: height, bytes: bytes)
}

func writePNG(_ raster: Raster, to path: String) throws {
    var mutable = raster.bytes
    guard let context = CGContext(
        data: &mutable,
        width: raster.width,
        height: raster.height,
        bitsPerComponent: 8,
        bytesPerRow: raster.width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ), let image = context.makeImage()
    else {
        throw VisualDiffError.imageCreation
    }
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw VisualDiffError.outputCreation(path)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw VisualDiffError.outputCreation(path)
    }
}

func run() throws {
    guard CommandLine.arguments.count == 6 else {
        throw VisualDiffError.usage
    }
    let referencePath = CommandLine.arguments[1]
    let actualPath = CommandLine.arguments[2]
    let diffPath = CommandLine.arguments[3]
    let overlayPath = CommandLine.arguments[4]
    let reportPath = CommandLine.arguments[5]

    let actualSource = try sourceImage(at: actualPath)
    let referenceSource = try sourceImage(at: referencePath)
    let width = actualSource.width
    let height = actualSource.height
    let actual = try rasterize(actualSource, width: width, height: height)
    let reference = try rasterize(referenceSource, width: width, height: height)

    let threshold = 12
    let pixelCount = width * height
    var differentPixels = 0
    var absoluteError = 0.0
    var squaredError = 0.0
    var diff = actual
    var overlay = actual

    for pixel in 0..<pixelCount {
        let offset = pixel * 4
        var maximumDelta = 0
        for channel in 0..<3 {
            let lhs = Int(reference.bytes[offset + channel])
            let rhs = Int(actual.bytes[offset + channel])
            let delta = abs(lhs - rhs)
            maximumDelta = max(maximumDelta, delta)
            absoluteError += Double(delta)
            squaredError += Double(delta * delta)
            diff.bytes[offset + channel] = UInt8(min(255, delta * 4))
            overlay.bytes[offset + channel] = UInt8((lhs + rhs) / 2)
        }
        if maximumDelta > threshold { differentPixels += 1 }
        diff.bytes[offset + 3] = 255
        overlay.bytes[offset + 3] = 255
    }

    let channelCount = Double(pixelCount * 3)
    let mae = absoluteError / channelCount
    let rmse = sqrt(squaredError / channelCount)
    let report: [String: Any] = [
        "schema_version": 1,
        "reference_source": referencePath,
        "actual_source": actualPath,
        "reference_original_size": [
            "width": referenceSource.width,
            "height": referenceSource.height,
        ],
        "comparison_size": ["width": width, "height": height],
        "masked_regions": [],
        "difference_threshold": threshold,
        "differing_pixel_ratio": Double(differentPixels) / Double(pixelCount),
        "mean_absolute_error": mae,
        "root_mean_square_error": rmse,
        "perceptual_similarity": max(0, 1 - (rmse / 255)),
    ]

    try writePNG(diff, to: diffPath)
    try writePNG(overlay, to: overlayPath)
    let data = try JSONSerialization.data(
        withJSONObject: report,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    try FileManager.default.createDirectory(
        at: URL(fileURLWithPath: reportPath).deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try data.write(to: URL(fileURLWithPath: reportPath), options: .atomic)
    print(String(decoding: data, as: UTF8.self))
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(2)
}
