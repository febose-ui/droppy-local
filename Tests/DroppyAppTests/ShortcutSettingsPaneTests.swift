import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class ShortcutSettingsPaneTests: XCTestCase {
    private func freshDefaults(_ name: String = #function) -> UserDefaults {
        TestDefaults.make("DroppyApp.Tests.\(name)").defaults
    }

    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testDefaultMappingsStorageKeysAndLauncherDefaultRemainUnchanged() {
        let primary = cmdKey | optionKey | controlKey
        XCTAssertEqual(ShortcutAction.toggleIsland.defaultCombo, KeyCombo(keyCode: kVK_ANSI_D, modifiers: primary))
        XCTAssertEqual(ShortcutAction.floatingPlayer.defaultCombo, KeyCombo(keyCode: kVK_ANSI_P, modifiers: primary))
        XCTAssertEqual(ShortcutAction.lockNowPlaying.defaultCombo, KeyCombo(keyCode: kVK_ANSI_L, modifiers: primary))
        XCTAssertEqual(ShortcutAction.openClipboard.defaultCombo, KeyCombo(keyCode: kVK_Space, modifiers: primary))
        for action in ShortcutAction.allCases where ![.toggleIsland, .floatingPlayer, .lockNowPlaying, .openClipboard].contains(action) {
            XCTAssertNil(action.defaultCombo, "\(action.rawValue) must not gain a default")
            XCTAssertEqual(action.storageKey, "settings.shortcut.\(action.rawValue)")
        }
        XCTAssertEqual(ShortcutListFilter.key, "settings.shortcuts.filter")
        XCTAssertEqual(LauncherCenter.defaultHotkey, KeyCombo(keyCode: kVK_Space, modifiers: shiftKey | optionKey))
    }

    func testEveryShortcutGroupIsDiscoverableInPaneOrder() {
        XCTAssertEqual(ShortcutPanePresentation.orderedGroups, [.shelf, .basket, .multiBasket, .clipboard])
        XCTAssertEqual(Set(ShortcutPanePresentation.orderedGroups), Set([.shelf, .basket, .multiBasket, .clipboard]))
    }

    func testPresentationSeparatesAssignedUnassignedAdvisoryAndConflict() {
        let assignedCombo = KeyCombo(keyCode: kVK_ANSI_S, modifiers: cmdKey)
        let advisoryCombo = KeyCombo(keyCode: kVK_Space, modifiers: optionKey)
        let combos: [ShortcutAction: KeyCombo] = [
            .shelfNowPlaying: assignedCombo,
            .newNote: advisoryCombo,
        ]

        let assigned = ShortcutBindingPresentation.make(for: .shelfNowPlaying, combos: combos, refused: [])
        XCTAssertEqual(assigned.state, .assigned)
        XCTAssertEqual(assigned.combo, assignedCombo)
        XCTAssertEqual(assigned.statusText, L10n.s("Shortcut assigned"))

        let unassigned = ShortcutBindingPresentation.make(for: .callBasket, combos: combos, refused: [])
        XCTAssertEqual(unassigned.state, .unassigned)
        XCTAssertNil(unassigned.combo)
        XCTAssertEqual(unassigned.statusText, L10n.s("No shortcut assigned"))

        let advisory = ShortcutBindingPresentation.make(for: .newNote, combos: combos, refused: [])
        XCTAssertEqual(advisory.state, .advisory)
        XCTAssertEqual(advisory.statusText, HotKeyAdvisor.advisories(for: advisoryCombo).first?.message)

        let conflict = ShortcutBindingPresentation.make(for: .newNote, combos: combos, refused: [.newNote])
        XCTAssertEqual(conflict.state, .conflict)
        XCTAssertEqual(conflict.statusText, HotKeyAdvisor.refusalNote(for: advisoryCombo))
    }

    func testRecorderAccessibilityValueReflectsStateWithoutEditing() {
        let combo = KeyCombo(keyCode: kVK_ANSI_D, modifiers: cmdKey | optionKey | controlKey)
        XCTAssertEqual(ShortcutField.accessibilityValue(isRecording: false, combo: combo), combo.display)
        XCTAssertEqual(ShortcutField.accessibilityValue(isRecording: false, combo: nil), L10n.s("No shortcut assigned"))
        XCTAssertEqual(ShortcutField.accessibilityValue(isRecording: true, combo: combo), L10n.s("Recording"))
    }

    func testCompactWidthShrinksOnlyThePaneTextColumnBudget() {
        XCTAssertEqual(ShortcutPaneLayout.width(for: SettingsMetrics.contentWidth), SettingsMetrics.contentWidth)
        let compact = ShortcutPaneLayout.width(for: 520)
        XCTAssertLessThan(compact, 520)
        XCTAssertGreaterThanOrEqual(compact, 240)
    }

    func testRenderingSyntheticStatesDoesNotPerformActionsOrRewriteMappings() throws {
        let defaults = freshDefaults()
        seedSyntheticShortcuts(in: defaults)
        let center = ShortcutCenter(defaults: defaults)
        let launcher = LauncherCenter(defaults: defaults)
        var performed: [ShortcutAction] = []
        var openedGroups: [ShortcutGroup] = []
        center.perform = { performed.append($0) }
        let combosBefore = center.combos
        let storedBefore = storedShortcutValues(in: defaults)

        for scheme in [ColorScheme.light, .dark] {
            for width in [CGFloat(504), SettingsMetrics.contentWidth] {
                let bitmap = try renderShortcutBitmap(center: center, launcher: launcher, scheme: scheme, width: width) {
                    openedGroups.append($0)
                }
                XCTAssertGreaterThan(bitmap.pixelsWide, 0)
                XCTAssertGreaterThan(bitmap.pixelsHigh, 0)
                XCTAssertTrue(hasVisibleContent(bitmap), "the synthetic pane must draw rows, not only its background")
            }
        }

        XCTAssertTrue(performed.isEmpty, "drawing a shortcut row must never dispatch its action")
        XCTAssertTrue(openedGroups.isEmpty, "drawing a group card must never open its editor")
        XCTAssertEqual(center.combos, combosBefore)
        XCTAssertEqual(storedShortcutValues(in: defaults), storedBefore)
        XCTAssertFalse(launcher.isEnabled)
        XCTAssertEqual(launcher.hotkey, LauncherCenter.defaultHotkey)
    }

    func testAdaptivePageBackgroundRespondsToLightAndDarkSchemes() throws {
        let defaults = freshDefaults()
        seedSyntheticShortcuts(in: defaults)
        let center = ShortcutCenter(defaults: defaults)
        let launcher = LauncherCenter(defaults: defaults)

        let light = try bitmapForShortcuts(center: center, launcher: launcher, scheme: .light, width: 504)
        let dark = try bitmapForShortcuts(center: center, launcher: launcher, scheme: .dark, width: 504)
        let lightBrightness = try XCTUnwrap(sampleBrightness(light))
        let darkBrightness = try XCTUnwrap(sampleBrightness(dark))
        XCTAssertGreaterThan(lightBrightness, 0.8)
        XCTAssertLessThan(darkBrightness, 0.2)
    }

    func testSyntheticSnapshotsAreWrittenWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["DROPPY_SHORTCUT_SETTINGS_SNAPSHOT_DIR"] else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let defaults = freshDefaults("snapshot")
        seedSyntheticShortcuts(in: defaults)
        let center = ShortcutCenter(defaults: defaults)
        let launcher = LauncherCenter(defaults: defaults)
        center.perform = { _ in XCTFail("snapshot rendering dispatched a shortcut") }

        for scheme in [ColorScheme.light, .dark] {
            for width in [CGFloat(504), SettingsMetrics.contentWidth] {
                let bitmap = try renderShortcutBitmap(center: center, launcher: launcher, scheme: scheme, width: width, height: 1400) { _ in
                    XCTFail("snapshot rendering opened a shortcut group")
                }
                XCTAssertTrue(hasVisibleContent(bitmap), "snapshot \(scheme) \(width) drew only its background")
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let schemeName = scheme == .light ? "light" : "dark"
                let widthName = width < SettingsMetrics.contentWidth ? "compact" : "regular"
                try png.write(to: url.appendingPathComponent("shortcuts-\(schemeName)-\(widthName).png"))
            }
        }
    }

    private func seedSyntheticShortcuts(in defaults: UserDefaults) {
        defaults.set(ShortcutCenter.none, forKey: ShortcutAction.toggleIsland.storageKey)
        defaults.set(KeyCombo(keyCode: kVK_ANSI_S, modifiers: cmdKey).stored, forKey: ShortcutAction.shelfNowPlaying.storageKey)
        defaults.set(KeyCombo(keyCode: kVK_Space, modifiers: optionKey).stored, forKey: ShortcutAction.newNote.storageKey)
        defaults.set(ShortcutCenter.none, forKey: ShortcutAction.callBasket.storageKey)
        defaults.set(ShortcutCenter.none, forKey: ShortcutAction.closeBaskets.storageKey)
        defaults.set(KeyCombo(keyCode: kVK_ANSI_P, modifiers: cmdKey).stored, forKey: ShortcutAction.newBasket.storageKey)
        defaults.set(ShortcutCenter.none, forKey: ShortcutAction.gatherBaskets.storageKey)
        defaults.set(KeyCombo(keyCode: kVK_ANSI_F, modifiers: cmdKey).stored, forKey: ShortcutAction.pauseClipboard.storageKey)
        defaults.set(ShortcutCenter.none, forKey: ShortcutAction.clearClipboard.storageKey)
    }

    private func storedShortcutValues(in defaults: UserDefaults) -> [String: String] {
        var values: [String: String] = [:]
        for action in ShortcutAction.allCases {
            values[action.storageKey] = defaults.object(forKey: action.storageKey).map { String(describing: $0) }
        }
        values[LauncherKeys.enabled] = defaults.object(forKey: LauncherKeys.enabled).map { String(describing: $0) }
        values[LauncherKeys.hotkey] = defaults.object(forKey: LauncherKeys.hotkey).map { String(describing: $0) }
        return values
    }

    private func renderShortcutBitmap(center: ShortcutCenter,
                                      launcher: LauncherCenter,
                                      scheme: ColorScheme,
                                      width: CGFloat,
                                      height: CGFloat = 1200,
                                      openGroup: @escaping (ShortcutGroup) -> Void = { _ in }) throws -> NSBitmapImageRep {
        let content = ShortcutSettingsContent(center: center, launcher: launcher, filter: "All", openGroup: openGroup)
            .environment(\.colorScheme, scheme)
            .frame(width: width, height: height)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: CGSize(width: width, height: height))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        for _ in 0..<4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        let bounds = host.bounds
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
        host.cacheDisplay(in: bounds, to: bitmap)
        return bitmap
    }

    private func bitmapForShortcuts(center: ShortcutCenter,
                                    launcher: LauncherCenter,
                                    scheme: ColorScheme,
                                    width: CGFloat) throws -> NSBitmapImageRep {
        try renderShortcutBitmap(center: center, launcher: launcher, scheme: scheme, width: width, height: 320)
    }

    private func sampleBrightness(_ bitmap: NSBitmapImageRep) -> CGFloat? {
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0,
              let color = bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else { return nil }
        return (color.redComponent + color.greenComponent + color.blueComponent) / 3
    }

    private func hasVisibleContent(_ bitmap: NSBitmapImageRep) -> Bool {
        guard bitmap.pixelsWide > 10, bitmap.pixelsHigh > 10,
              let background = bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else { return false }
        for x in stride(from: 4, to: bitmap.pixelsWide - 4, by: max(1, bitmap.pixelsWide / 24)) {
            for y in stride(from: 4, to: bitmap.pixelsHigh - 4, by: max(1, bitmap.pixelsHigh / 24)) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let delta = abs(color.redComponent - background.redComponent)
                    + abs(color.greenComponent - background.greenComponent)
                    + abs(color.blueComponent - background.blueComponent)
                if delta > 0.08 { return true }
            }
        }
        return false
    }


}
