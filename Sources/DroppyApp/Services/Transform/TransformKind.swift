import Foundation

/// Errors shared by the file transforms. Messages describe the failure without
/// exposing any input contents, paths or prompts.
enum TransformError: Error, LocalizedError {
    case unsupportedFormat
    case unreadable
    case exportFailed
    case invalidRange
    case commandFailed(String)
    case notAvailable(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "That file type isn’t supported for this transform."
        case .unreadable: "The file couldn’t be read."
        case .exportFailed: "The transform couldn’t be completed."
        case .invalidRange: "That page range isn’t valid."
        case .commandFailed(let detail): "The tool failed: \(detail)"
        case .notAvailable(let reason): reason
        }
    }
}

/// The transforms offered by the Transform sheet. Raw values are stable so a
/// saved tile keeps pointing at the same transform.
enum TransformKind: String, CaseIterable, Identifiable, Sendable {
    case zip, unzip, tarArchive, untar, extract7zRAR
    case compressImage, compressVideo
    case resizeImage, rotateImage, trimVideo, makeGIF
    case combinePDF, splitPDF, compressPDF
    case stripMetadata, removeBackground

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zip: "Zip"
        case .unzip: "Unzip"
        case .tarArchive: "Make tar"
        case .untar: "Unpack tar"
        case .extract7zRAR: "Extract 7z / RAR"
        case .compressImage: "Shrink image"
        case .compressVideo: "Shrink video"
        case .resizeImage: "Resize image"
        case .rotateImage: "Rotate image"
        case .trimVideo: "Trim video"
        case .makeGIF: "Make GIF"
        case .combinePDF: "Merge PDFs"
        case .splitPDF: "Split PDF"
        case .compressPDF: "Shrink PDF"
        case .stripMetadata: "Remove metadata"
        case .removeBackground: "Remove background"
        }
    }

    var symbol: String {
        switch self {
        case .zip: "doc.zipper"
        case .unzip: "square.on.square"
        case .tarArchive, .untar: "archivebox"
        case .extract7zRAR: "archivebox.extract"
        case .compressImage, .compressVideo: "arrow.down.right.and.arrow.up.left"
        case .resizeImage: "aspectratio"
        case .rotateImage: "rotate.right"
        case .trimVideo: "scissors"
        case .makeGIF: "photo.stack"
        case .combinePDF: "rectangle.on.rectangle"
        case .splitPDF: "square.split.2x1"
        case .compressPDF: "doc.badge.gearshape"
        case .stripMetadata: "hand.raised.slash"
        case .removeBackground: "wand.and.stars"
        }
    }

    var section: String {
        switch self {
        case .zip, .unzip, .tarArchive, .untar, .extract7zRAR: "Archive"
        case .compressImage, .resizeImage, .rotateImage, .makeGIF, .removeBackground: "Image"
        case .compressVideo, .trimVideo: "Video"
        case .combinePDF, .splitPDF, .compressPDF: "PDF"
        case .stripMetadata: "Clean up"
        }
    }

    var detail: String {
        switch self {
        case .zip: "Bundle the files into one zip."
        case .unzip: "Unpack a zip into a new folder."
        case .tarArchive: "Bundle the files into a tar."
        case .untar: "Unpack a tar into a new folder."
        case .extract7zRAR: "Unpack 7z or RAR archives."
        case .compressImage: "Lower JPEG quality until it fits a size."
        case .compressVideo: "Re-export a video at a lower bitrate."
        case .resizeImage: "Fit, fill or set exact pixel size."
        case .rotateImage: "Turn an image 90, 180 or 270 degrees."
        case .trimVideo: "Keep only a chosen slice of a video."
        case .makeGIF: "Build an animated GIF from stills."
        case .combinePDF: "Join several PDFs into one."
        case .splitPDF: "Pull page ranges into separate PDFs."
        case .compressPDF: "Re-encode page images to save space."
        case .stripMetadata: "Drop EXIF, TIFF and document metadata."
        case .removeBackground: "Cut out the subject to a transparent PNG."
        }
    }

    /// A short reason to show on a dimmed option, or nil when it is available.
    /// The 7z/RAR option depends on an installed tool, checked lazily.
    var unavailableReason: String? {
        switch self {
        case .extract7zRAR: ArchiveTools.detect().comingLaterReason
        default: nil
        }
    }
}

/// Result of a transform, reported to the sheet and to a Live Activity.
struct TransformResult: Sendable {
    var outputs: [URL]
    var note: String?
    var removedFields: [String]

    static func single(_ url: URL, note: String? = nil, removedFields: [String] = []) -> TransformResult {
        TransformResult(outputs: [url], note: note, removedFields: removedFields)
    }
}
