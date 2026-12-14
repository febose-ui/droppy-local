import AppKit
import Combine
import CoreAudio
import Network

/// Whether every island is closed, for messages that only matter then.
@MainActor
enum NotchFocus {
    static var isClosed = true {
        didSet {
            guard isClosed != oldValue else { return }
            SystemStatsService.shared.islandOpenChanged(!isClosed)
            NowPlayingService.shared.setWatched("island", !isClosed)
        }
    }
}

/// Shared display-brightness value for command tiles. Reading DisplayServices
/// is a synchronous XPC, so views never perform it in `body`; the one cold
/// read is structured off-main and later changes arrive through the registered watcher.
@MainActor
final class BrightnessState: ObservableObject {
    static let shared = BrightnessState()

    @Published var level: Float?
    var loadInFlight = false

    func ensureLoaded() {
        guard level == nil, !loadInFlight else { return }
        loadInFlight = true
        let display = BrightnessReader.displayID
        Task { [weak self] in
            let level = await StructuredOffMain.immediate(priority: .utility) { BrightnessReader.level(display: display) }
            guard let self else { return }
            if self.level == nil { self.level = level }
            self.loadInFlight = false
        }
    }

    func noteLevel(_ level: Float) {
        self.level = level
    }

    /// Snapshot harness only: brightness is host hardware state and otherwise
    /// changes between two nominally identical matrix passes.
    func seedForPreview(level: Float?) {
        self.level = level
        loadInFlight = false
    }
}

/// Reads the main built-in display's brightness (0…1) from the private
/// DisplayServices framework, loaded at run time; nil when unavailable.
enum BrightnessReader {
    typealias Getter = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias ChangeHandler = @convention(c) (UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
    typealias CanChange = @convention(c) (UInt32) -> Int32
    typealias Register = @convention(c) (UInt32, UInt32, ChangeHandler) -> Int32
    typealias Unregister = @convention(c) (UInt32, UInt32) -> Int32

    static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }

    static let getter: Getter? = symbol("DisplayServicesGetBrightness", as: Getter.self)
    static let canChange: CanChange? = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)
    static let register: Register? = symbol("DisplayServicesRegisterForBrightnessChangeNotifications", as: Register.self)
    static let unregister: Unregister? = symbol("DisplayServicesUnregisterForBrightnessChangeNotifications", as: Unregister.self)

    static let changeHandler: ChangeHandler = { _, display, _, _, _ in
        guard let level = BrightnessReader.level(display: display) else { return }
        onMain { LiveActivityCenter.shared.brightnessDidChange(level) }
    }

    /// Capability only: unlike a brightness read, this must not make the
    /// CoreBrightness XPC that used to run once at launch. Where the older
    /// capability symbol is absent, keep the legacy optimistic behaviour and
    /// let an actual read decide.
    static var available: Bool {
        guard getter != nil else { return false }
        if let canChange { return canChange(displayID) != 0 }
        return true
    }

    static var displayID: UInt32 {
        (NSScreen.screens.first { $0.localizedName.lowercased().contains("built-in") }?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func level(display: UInt32? = nil) -> Float? {
        guard let getter else { return nil }
        var value: Float = 0
        return getter(display ?? displayID, &value) == 0 ? max(0, min(1, value)) : nil
    }

    static func registerForBrightnessChanges() -> Bool {
        guard let canChange, canChange(displayID) != 0, let register else { return false }
        return register(displayID, displayID, changeHandler) == 0
    }

    static func unregisterForBrightnessChanges() {
        guard let unregister else { return }
        _ = unregister(displayID, displayID)
    }
}
