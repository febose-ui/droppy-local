import Foundation

/// Errors shared by the file transforms. Messages describe the failure without
/// exposing any input contents, paths or prompts.
enum TransformError: Error, LocalizedError {
    case unsupportedFormat
    case unreadable
    case missingInput(String)
    case unreadableInput(String)
    case exportFailed
    case invalidRange
    case commandFailed(String)
    case notAvailable(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: L10n.s("That file type isn’t supported for this transform.")
        case .unreadable: L10n.s("The file couldn’t be read.")
        case .missingInput(let filename): L10n.f("The file “%@” isn’t there any more.", filename)
        case .unreadableInput(let filename): L10n.f("The file “%@” couldn’t be read.", filename)
        case .exportFailed: L10n.s("The transform couldn’t be completed.")
        case .invalidRange: L10n.s("That page range isn’t valid.")
        case .commandFailed(let detail): L10n.f("The tool failed: %@", detail)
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
        case .zip: L10n.s("Zip")
        case .unzip: L10n.s("Unzip")
        case .tarArchive: L10n.s("Make tar")
        case .untar: L10n.s("Unpack tar")
        case .extract7zRAR: L10n.s("Extract 7z / RAR")
        case .compressImage: L10n.s("Shrink image")
        case .compressVideo: L10n.s("Shrink video")
        case .resizeImage: L10n.s("Resize image")
        case .rotateImage: L10n.s("Rotate image")
        case .trimVideo: L10n.s("Trim video")
        case .makeGIF: L10n.s("Make GIF")
        case .combinePDF: L10n.s("Merge PDFs")
        case .splitPDF: L10n.s("Split PDF")
        case .compressPDF: L10n.s("Shrink PDF")
        case .stripMetadata: L10n.s("Remove metadata")
        case .removeBackground: L10n.s("Remove background")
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

    /// The grid section, as a catalog key — the sheet resolves it for display.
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
        case .zip: L10n.s("Bundle the files into one zip.")
        case .unzip: L10n.s("Unpack a zip into a new folder.")
        case .tarArchive: L10n.s("Bundle the files into a tar.")
        case .untar: L10n.s("Unpack a tar into a new folder.")
        case .extract7zRAR: L10n.s("Unpack 7z or RAR archives.")
        case .compressImage: L10n.s("Lower JPEG quality until it fits a size.")
        case .compressVideo: L10n.s("Re-export a video at a lower bitrate.")
        case .resizeImage: L10n.s("Fit, fill or set exact pixel size.")
        case .rotateImage: L10n.s("Turn an image 90, 180 or 270 degrees.")
        case .trimVideo: L10n.s("Keep only a chosen slice of a video.")
        case .makeGIF: L10n.s("Build an animated GIF from stills.")
        case .combinePDF: L10n.s("Join several PDFs into one.")
        case .splitPDF: L10n.s("Pull page ranges into separate PDFs.")
        case .compressPDF: L10n.s("Re-encode page images to save space.")
        case .stripMetadata: L10n.s("Drop EXIF, TIFF and document metadata.")
        case .removeBackground: L10n.s("Cut out the subject to a transparent PNG.")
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
