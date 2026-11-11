import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class MediaControlsRenderTests: XCTestCase {
    func testSharedMediaControlsRenderWithoutPlayerOrPersonalState() throws {
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { nil }, scriptExecutor: { _, done in done(nil) })
            for scheme in [ColorScheme.light, .dark] {
                let content = VStack {
                    TransportControls(player: player)
                    PlayerProgressBar(player: player)
                    HomeWaveform(isPlaying: false, tint: .white).frame(height: 20)
                    LiveWaveform().frame(height: 20)
                }
                .padding().frame(width: 320)
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: content)
                let image = try XCTUnwrap(renderer.nsImage)
                XCTAssertEqual(image.size.width, 320)
                XCTAssertGreaterThan(image.size.height, 60)
        }
        XCTAssertNil(player.source)
        XCTAssertFalse(player.isPlaying)
    }
}
