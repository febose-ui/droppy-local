import AppKit
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Cuts the prominent subject out of a still with Vision's foreground instance
/// mask (macOS 14+) and writes a transparent PNG. The output path is always
/// fresh, so the source is never touched.
enum BackgroundRemover {
    static var unsupportedLabel: String { L10n.s("Coming later — background removal needs macOS 14 or later") }

    /// Pure label used to dim the option on an unsupported system.
    static func availabilityLabel(supported: Bool) -> String? {
        supported ? nil : unsupportedLabel
    }

    @discardableResult
    static func remove(_ url: URL, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        guard #available(macOS 14, *) else { throw TransformError.notAvailable(unsupportedLabel) }
        return try await Task.detached(priority: .userInitiated) {
            guard #available(macOS 14, *) else { throw TransformError.notAvailable(unsupportedLabel) }
            progress?(.started)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw TransformError.unreadable
            }

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let observation = request.results?.first else { throw TransformError.exportFailed }

            let buffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances,
                from: handler,
                croppedToInstancesExtent: false
            )
            let ciImage = CIImage(cvPixelBuffer: buffer)
            guard let cutout = CIContext().createCGImage(ciImage, from: ciImage.extent) else {
                throw TransformError.exportFailed
            }

            let parent = folder ?? url.deletingLastPathComponent()
            let base = "\(url.deletingPathExtension().lastPathComponent) cutout"
            var output = parent.appendingPathComponent(base).appendingPathExtension("png")
            var number = 2
            while FileManager.default.fileExists(atPath: output.path) {
                output = parent.appendingPathComponent("\(base) \(number)").appendingPathExtension("png")
                number += 1
            }
            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, UTType.png.identifier as CFString, 1, nil
            ) else { throw TransformError.exportFailed }
            CGImageDestinationAddImage(destination, cutout, nil)
            guard CGImageDestinationFinalize(destination) else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult.single(output, note: L10n.s("Transparent PNG · original untouched"))
        }.value
    }
}
