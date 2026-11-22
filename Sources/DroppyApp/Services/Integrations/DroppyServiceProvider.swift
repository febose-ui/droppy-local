import AppKit
import Foundation

/// Receives files sent from Finder's Services menu. The lead registers this
/// provider with `NSRegisterServicesProvider(DroppyServiceProvider.portName)`
/// using the same port name declared as `NSPortName` in `Info.plist`.
@objc(DroppyServiceProvider)
final class DroppyServiceProvider: NSObject {
    static let portName = IntegrationServiceConfiguration.servicePortName
    static let message = IntegrationServiceConfiguration.serviceMessage

    /// The selector must match `NSMessage` in `Info.plist`. Errors are reported
    /// through the standard services `error` out-parameter, never logged.
    @objc func addFilesToDroppyTray(_ pboard: NSPasteboard,
                                    userData: String,
                                    error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = Self.fileURLs(from: pboard)
        guard !files.isEmpty else {
            error.pointee = "No files were found on the pasteboard." as NSString
            return
        }
        onMain {
            // The Tray page is gone; the files park in a Basket slot, the
            // visible file surface.
            BasketDelivery.add(files)
        }
    }

    /// Pure extraction, so the file-type contract can be tested with a named
    /// pasteboard without exercising the live Services registration.
    static func fileURLs(from pboard: NSPasteboard) -> [URL] {
        let objects = pboard.readObjects(forClasses: [NSURL.self], options: nil) as? [NSURL] ?? []
        return objects.map { $0 as URL }
            .filter { $0.isFileURL && !$0.path.isEmpty && FileManager.default.fileExists(atPath: $0.path) }
    }
}
