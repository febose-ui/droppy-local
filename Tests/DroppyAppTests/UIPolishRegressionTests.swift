import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class UIPolishRegressionTests: XCTestCase {
    func testEveryTransformKindSymbolResolvesOnThisMacOS() {
        for kind in TransformKind.allCases {
            XCTAssertNotNil(
                NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil),
                "TransformKind.\(kind.rawValue) uses missing SF Symbol '\(kind.symbol)'"
            )
        }
    }

    func testCommandCenterAndTransformReplacementSymbolsResolve() {
        let symbols = ["arrow.up.bin", "dot.radiowaves.left.and.right"]
        for name in symbols {
            XCTAssertNotNil(
                NSImage(systemSymbolName: name, accessibilityDescription: nil),
                "Missing SF Symbol '\(name)'"
            )
        }
    }

    func testNowPlayingLockWindowClosesAndReleasesOnHide() {
        LifecycleProbe.assertReleased("now playing lock panel") {
            let controller = NowPlayingLockWindowController()
            let panel = controller.preparePanel()
            panel.alphaValue = 0
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            panel.orderBack(nil)
            return panel
        } close: { panel in
            panel.orderOut(nil)
            panel.close()
            panel.contentView = nil
        }
    }

    func testNowPlayingLockControllerHideClearsPanel() {
        let controller = NowPlayingLockWindowController()
        let panel = controller.preparePanel()
        XCTAssertFalse(panel.isReleasedWhenClosed)
        panel.alphaValue = 0
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        panel.orderBack(nil)
        controller.hide()
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(panel.contentView)
    }

    func testFileIdentityCurrentPathAndChipNameAvoidDeprecatedCStringInit() {
        let chip = SystemStatsService.readChipName()
        XCTAssertFalse(chip.isEmpty)
        XCTAssertFalse(chip.contains("\0"))
        if let attrs = try? FileManager.default.attributesOfItem(atPath: "/"),
           let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value {
            let resolved = FileIdentity.currentPath(ofInode: inode, onVolumeOf: "/")
            XCTAssertEqual(resolved, "/")
        }
    }
}
