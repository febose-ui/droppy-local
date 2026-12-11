import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Breaks the heaviest Settings panes (Live Activities, Clipboard, Converter)
/// into the work their first committed frame actually pays for: generated
/// banner art, synchronous permission probes, row construction and repeat
/// visits. The numbers are printed rather than gated in debug; the release
/// gate lives in `SettingsRedrawTests.testSettingsPaneSwitchLatency`.
@MainActor
final class SettingsPaneCostTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        // `isReleasedWhenClosed = false` keeps these probe windows alive after
        // close; tearing down their content view is what disconnects SwiftUI's
        // service subscriptions (notably ClipboardService.shared observers).
        windows.forEach { window in
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func firstFrameMs<V: View>(_ view: V, height: CGFloat = 700) -> Double {
        let model = SettingsModel()
        let root = view
            .environmentObject(model)
            .frame(width: SettingsMetrics.contentWidth)
            .preferredColorScheme(.dark)
        let size = CGSize(width: SettingsMetrics.contentWidth + 40, height: height)
        let start = Date()
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return Date().timeIntervalSince(start) * 1000
    }

    private func medianMs<V: View>(_ iterations: Int = 3, height: CGFloat = 700, _ make: @escaping () -> V) -> Double {
        var samples: [Double] = []
        for _ in 0..<iterations { samples.append(firstFrameMs(make(), height: height)) }
        samples.sort()
        return samples[samples.count / 2]
    }


    private func fingerprint(_ image: NSImage) -> String {
        guard let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
              let bytes = rep.bitmapData else { return "missing" }
        var hash: UInt64 = 0xcbf29ce484222325
        for y in 0..<rep.pixelsHigh {
            let row = bytes.advanced(by: y * rep.bytesPerRow)
            for x in 0..<(rep.pixelsWide * 4) {
                hash ^= UInt64(row[x])
                hash &*= 0x100000001b3
            }
        }
        return String(repeating: "0", count: max(0, 16 - String(hash, radix: 16).count)) + String(hash, radix: 16)
    }

    private func timeMs(_ work: () -> Void) -> Double {
        let start = Date()
        work()
        return Date().timeIntervalSince(start) * 1000
    }

    func testLiveActivitiesAndClipboardSectionCost() {
        // Warm shared machinery (fonts, NSSwitch class, SF Symbols) once so
        // the first measured pane doesn't carry the process's cold start.
        _ = firstFrameMs(SCard { SToggleRow("Warm", key: "warm.toggle") })

        var parts: [(String, Double)] = []

        // The first complete pane visit pays its fixed-seed banner. Repeating
        // the same pane then measures rows/layout with that art already cached.
        parts.append(("live.pane.cold", firstFrameMs(LiveActivitiesPane())))
        parts.append(("live.pane.warm", medianMs { LiveActivitiesPane() }))
        parts.append(("clip.pane.cold", firstFrameMs(ClipboardPane())))
        parts.append(("clip.pane.warm", medianMs { ClipboardPane() }))

        // A banner measured twice at one unused seed separates pixel generation
        // plus first bitmap use from a redraw of the already-cached image.
        parts.append(("live.banner.cold", firstFrameMs(CloudBanner(width: 704, height: 190, seed: 814) { LiveMock() }, height: 230)))
        parts.append(("live.banner.warm", medianMs(height: 230) { CloudBanner(width: 704, height: 190, seed: 814) { LiveMock() } }))
        parts.append(("clip.banner.cold", firstFrameMs(CloudBanner(width: 684, height: 188, seed: 812) { ClipCardsMock() }, height: 230)))
        parts.append(("clip.banner.warm", medianMs(height: 230) { CloudBanner(width: 684, height: 188, seed: 812) { ClipCardsMock() } }))

        // Unique seeds force generation even though the production banner keys
        // are now warm; this isolates the pixel-generation cost itself.
        parts.append(("art.live", timeMs { _ = CloudArt.image(width: 704, height: 190, seed: 914) }))
        parts.append(("art.clipboard", timeMs { _ = CloudArt.image(width: 684, height: 188, seed: 912) }))
        parts.append(("art.thumb", timeMs { _ = CloudArt.image(width: 73, height: 50, seed: 911) }))

        // Browser automation consent is an Apple-events syscall per browser;
        // measure the exact synchronous work the pane performs in body.
        let browsers = BrowserRegistry.installed()
        parts.append(("browser.registry", timeMs { _ = BrowserRegistry.installed() }))
        parts.append(("browser.statuses", timeMs { for browser in browsers { _ = BrowserAutomation.status(for: browser) } }))
        parts.append(("browser.section", medianMs { BrowserPlaybackSettings() }))

        // Section-level reference points make it clear whether a regression is
        // rows/settings storage or one of the service-backed cards.
        parts.append(("toggles18", medianMs {
            SCard {
                ForEach(0..<18, id: \.self) { i in SToggleRow("Row \(i)", key: "cost.row\(i)", subtitle: "Subtitle", help: "Help") }
            }
        }))
        // Clipboard's remaining cost is not switches alone: measure each
        // AppKit-backed control family the pane puts near the top.
        parts.append(("checks3", medianMs {
            SCard {
                SRow(title: "Show") {
                    HStack(spacing: 18) {
                        SCheck("Type filters", key: "cost.check1")
                        SCheck("Titles", key: "cost.check2", on: true)
                        SCheck("Source app icon", key: "cost.check3", on: true)
                    }
                }
            }
        }))
        parts.append(("menurow", medianMs {
            SCard { SMenuRow(title: "Menu", key: "cost.menu", options: ["One", "Two"], selected: "One") }
        }))
        parts.append(("sliderrow", medianMs {
            SCard { SSliderRow("Slider", key: "cost.slider", range: 10...500, initial: 500, snap: 10, trackWidth: 247, chip: false) { value in "\(Int(value))" } }
        }))
        parts.append(("speedrow", medianMs {
            SCard { SSpeedRow("Animation speed", key: "cost.speed") }
        }))
        parts.append(("stepperrow", medianMs {
            SCard {
                SRow(title: "Size cap") {
                    HStack(spacing: 9) {
                        Stepper("", value: .constant(100.0), in: 0...1000, step: 10).labelsHidden().controlSize(.small)
                        Text("100 MB").font(DroppyUI.emphasisFont()).fixedSize()
                    }
                }
            }
        }))
        parts.append(("buttonrow", medianMs {
            SCard { SButtonRow(title: "Import", button: "Import history…") { } }
        }))
        parts.append(("hooks", medianMs { AgentHookSettings() }))
        parts.append(("privacy", medianMs { AgentPrivacySettings() }))
        parts.append(("applist", medianMs { SAppList(key: "cost.apps") }))
        print("SETTINGS_SECTION_COST_MS browsers=\(browsers.count) " + parts.map { String(format: "%@=%.1f", $0.0, $0.1) }.joined(separator: " "))
    }

    /// The Converter pane became the slowest first visit once the Live
    /// Activities and Clipboard seams were cut. Break it into its three
    /// sections so a fix targets the real cost instead of the pane as a whole.
    func testConverterPaneSectionCost() {
        _ = firstFrameMs(SCard { SToggleRow("Warm", key: "warm.toggle") })
        let defaults = TestDefaults.make().defaults
        let recipeStore = DropRecipeStore(defaults: defaults)
        _ = recipeStore.create(name: "Web Screenshots", destinationPath: FileManager.default.temporaryDirectory.path)
        let historyStore = DropRecipeHistoryStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("converter-cost-\(UUID().uuidString).json"))
        let session = DropRecipeSession(store: recipeStore, historyStore: historyStore, revealOutputs: { _ in })

        let parts: [(String, Double)] = [
            ("converter.pane", firstFrameMs(ConverterPane(recipeStore: recipeStore, recipeSession: session))),
            ("converter.recent_closed", firstFrameMs(
                DropRecipeRecentSearchView(session: session, compact: false, onStaged: {})
            )),
            ("converter.recent_open", firstFrameMs(
                DropRecipeRecentSearchView(session: session, compact: false, initiallyOpen: true, onStaged: {})
            )),
            ("converter.recipes", firstFrameMs(DropRecipesSection(store: recipeStore, session: session))),
        ]
        print("CONVERTER_SECTION_COST_MS " + parts.map { String(format: "%@=%.1f", $0.0, $0.1) }.joined(separator: " "))
        let fingerprints = [(704, 190, 14), (684, 188, 12), (73, 50, 11), (104, 50, 13)]
            .map { width, height, seed in "\(width)x\(height)-\(seed)=\(fingerprint(CloudArt.image(width: width, height: height, seed: seed)))" }
            .joined(separator: " ")
        print("CLOUD_ART_FNV64 \(fingerprints)")
    }
}
