import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
final class QuickActionDropFeedbackTests: XCTestCase {
    func testSupportedQuickActionMappingRemainsTheSame() {
        XCTAssertEqual(QuickAction.allCases.map(\.rawValue), [
            "tray", "shareLink", "airDrop", "convert", "mail", "messages", "copy", "ocr", "reveal", "trash", "transform",
        ])
        XCTAssertEqual(QuickAction.defaultTiles, [.clips, .shareLink, .airDrop, .convert])
        XCTAssertEqual(QuickAction.maximumTiles, 5)
        XCTAssertEqual(QuickAction.parse(nil), QuickAction.defaultTiles)
        XCTAssertEqual(QuickAction.parse("mail,bogus,tray"), [.mail, .clips])
        XCTAssertEqual(QuickAction.parse("mail,mail,tray,mail"), [.mail, .clips])
        XCTAssertEqual(QuickAction.serialize([.airDrop, .ocr]), "airDrop,ocr")

        let titles: [QuickAction: String] = [
            .clips: "Add to Clips",
            .shareLink: "Copy local link",
            .airDrop: "AirDrop",
            .convert: "Convert",
            .mail: "Mail",
            .messages: "Messages",
            .copy: "Copy",
            .ocr: "Copy Text (OCR)",
            .reveal: "Show in Finder",
            .trash: "Move to Trash",
            .transform: "Transform…",
        ]
        let symbols: [QuickAction: String] = [
            .clips: "doc.on.clipboard.fill",
            .shareLink: "link",
            .airDrop: "dot.radiowaves.left.and.right",
            .convert: "arrow.triangle.2.circlepath",
            .mail: "envelope.fill",
            .messages: "message.fill",
            .copy: "doc.on.doc.fill",
            .ocr: "text.viewfinder",
            .reveal: "folder.fill",
            .trash: "trash.fill",
            .transform: "wand.and.stars",
        ]
        for action in QuickAction.allCases {
            XCTAssertEqual(action.title, titles[action], "\(action.rawValue) title")
            XCTAssertEqual(action.symbol, symbols[action], "\(action.rawValue) symbol")
        }
    }

    func testUniversalActionsStayAvailableForEveryFilePayloadType() {
        let typedPayloads = [[identifiers(.pdf)], [identifiers(.plainText)], [identifiers(.folder)]]
        for action in QuickAction.allCases where action != .convert && action != .ocr {
            for payload in typedPayloads {
                XCTAssertEqual(QuickActionDropSupport.availability(of: action, providerTypes: payload), .available,
                               "\(action.rawValue) must not gain a payload-type restriction")
            }
        }
    }

    func testConvertAvailabilityMatchesExistingImageVideoAudioContract() {
        for type in [UTType.jpeg, .png, .heic, .movie, .audio] {
            XCTAssertEqual(QuickActionDropSupport.availability(of: .convert, providerTypes: [identifiers(type)]), .available,
                           "\(type.identifier) is within the converter's existing types")
        }
        for type in [UTType.pdf, .plainText, .folder, .zip] {
            XCTAssertEqual(QuickActionDropSupport.availability(of: .convert, providerTypes: [identifiers(type)]), .unavailable,
                           "\(type.identifier) is outside the converter's existing types")
        }
        XCTAssertEqual(
            QuickActionDropSupport.availability(of: .convert, providerTypes: [identifiers(.pdf), identifiers(.jpeg)]),
            .available,
            "a mixed drop remains available when at least one file can already be converted"
        )
    }

    func testOCRAvailabilityMatchesExistingImageOnlyContract() {
        for type in [UTType.jpeg, .png, .heic] {
            XCTAssertEqual(QuickActionDropSupport.availability(of: .ocr, providerTypes: [identifiers(type)]), .available)
        }
        for type in [UTType.pdf, .plainText, .movie, .audio, .folder] {
            XCTAssertEqual(QuickActionDropSupport.availability(of: .ocr, providerTypes: [identifiers(type)]), .unavailable)
        }
    }

    func testOpaquePayloadsNeverProduceFalseUnavailableFeedback() {
        let opaque = [UTType.fileURL.identifier, UTType.url.identifier, UTType.item.identifier]
        XCTAssertEqual(QuickActionDropSupport.availability(of: .convert, providerTypes: [opaque]), .unknown)
        XCTAssertEqual(QuickActionDropSupport.availability(of: .ocr, providerTypes: [opaque]), .unknown)
        XCTAssertEqual(
            QuickActionDropSupport.availability(of: .ocr, providerTypes: [identifiers(.plainText), opaque]),
            .unknown,
            "one opaque item means the payload may still contain a supported image"
        )
    }

    func testMovingAwayAlwaysReturnsToIdleRegardlessOfPayloadSupport() {
        for availability in [QuickActionDropAvailability.available, .unknown, .unavailable] {
            XCTAssertEqual(QuickActionDropFeedback.make(isTargeted: false, availability: availability), .idle)
        }
        XCTAssertEqual(QuickActionDropFeedback.make(isTargeted: true, availability: .available), .highlighted)
        XCTAssertEqual(QuickActionDropFeedback.make(isTargeted: true, availability: .unknown), .highlighted)
        XCTAssertEqual(QuickActionDropFeedback.make(isTargeted: true, availability: .unavailable), .unavailable)
    }

    func testTileFootprintAndNormalTargetScaleAreUnchangedWhileReduceMotionDisablesScale() {
        XCTAssertEqual(QuickActionTileMetrics.size, CGSize(width: 42, height: 32))
        XCTAssertEqual(QuickActionTileMetrics.scale(for: .highlighted, reduceMotion: false), 1.08)
        XCTAssertEqual(QuickActionTileMetrics.scale(for: .highlighted, reduceMotion: true), 1)
        XCTAssertEqual(QuickActionTileMetrics.scale(for: .unavailable, reduceMotion: false), 1)
        XCTAssertEqual(QuickActionTileMetrics.scale(for: .idle, reduceMotion: false), 1)
    }

    func testSyntheticPresentationRendersInLightDarkAndReducedMotion() throws {
        let tiles: [QuickAction] = [.clips, .shareLink, .ocr, .reveal, .transform]
        for scheme in [ColorScheme.light, .dark] {
            for reduceMotion in [false, true] {
                let content = QuickActionsBarPresentation(
                    tiles: tiles,
                    syntheticFeedback: [.ocr: .unavailable],
                    reduceMotionOverride: reduceMotion
                )
                .frame(width: 240, height: 70)
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: content)
                let image = try XCTUnwrap(renderer.nsImage)
                XCTAssertEqual(image.size.width, 240, accuracy: 1)
                XCTAssertGreaterThan(image.size.height, 40)
            }
        }
    }

    private func identifiers(_ type: UTType) -> [String] {
        [type.identifier, UTType.fileURL.identifier, UTType.url.identifier]
    }
}
