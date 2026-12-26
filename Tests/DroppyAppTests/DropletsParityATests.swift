import XCTest
@testable import DroppyApp

/// Pure tests for AREA 10 part A. No real permission is requested, no network
/// request is made and the live clipboard is never touched: only the bounded,
/// testable logic behind each droplet is exercised here.
@MainActor
final class DropletsParityATests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: Timer

    func testTimerClampingFormattingAndPhases() {
        XCTAssertEqual(TimerDropletLogic.clamp(-5), 0)
        XCTAssertEqual(TimerDropletLogic.clamp(30 * 3600), 24 * 3600)
        XCTAssertEqual(TimerDropletLogic.clamp(.nan), 0)
        XCTAssertEqual(TimerDropletLogic.clamp(.infinity), 24 * 3600)

        XCTAssertEqual(TimerDropletLogic.format(0), "00:00")
        XCTAssertEqual(TimerDropletLogic.format(65), "01:05")
        XCTAssertEqual(TimerDropletLogic.format(3661), "1:01:01")
        XCTAssertEqual(TimerDropletLogic.format(0.4), "00:01", "countdown rounds up")

        XCTAssertEqual(TimerDropletLogic.nextPhase(after: .focus, completedFocusBlocks: 0), .shortBreak)
        XCTAssertEqual(TimerDropletLogic.nextPhase(after: .focus, completedFocusBlocks: 3, longBreakEvery: 4), .shortBreak)
        XCTAssertEqual(TimerDropletLogic.nextPhase(after: .focus, completedFocusBlocks: 4, longBreakEvery: 4), .longBreak)
        XCTAssertEqual(TimerDropletLogic.nextPhase(after: .shortBreak, completedFocusBlocks: 4), .focus)
        XCTAssertEqual(TimerDropletLogic.nextPhase(after: .longBreak, completedFocusBlocks: 4), .focus)

        XCTAssertEqual(TimerDropletLogic.duration(for: .focus, focusMinutes: 25, shortMinutes: 5, longMinutes: 15), 1500)
        XCTAssertEqual(TimerDropletLogic.duration(for: .longBreak, focusMinutes: 25, shortMinutes: 5, longMinutes: 15), 900)
        XCTAssertEqual(TimerDropletLogic.minutesToSeconds(99999), 24 * 3600)
    }

    @MainActor
    func testTimerServiceSelectPhaseAndAdvance() {
        let defaults = TestDefaults.make().defaults
        defaults.set(10, forKey: DropletKeys.timerFocusMinutes)
        defaults.set(true, forKey: DropletKeys.timer)
        let service = TimerDropletService(defaults: defaults)
        XCTAssertEqual(service.remaining, 600)
        XCTAssertEqual(service.selectPhase(.shortBreak), .shortBreak)
        XCTAssertEqual(service.remaining, 300, "short break default is five minutes")
        XCTAssertEqual(service.advance(), .focus)
        XCTAssertEqual(service.completedFocusBlocks, 0, "a break does not count as a focus block")
    }

    // MARK: Weather

    func testWeatherParsesOpenMeteoAndRejectsGarbage() {
        let json = #"""
        {"current":{"temperature_2m":14.3,"weather_code":2,"is_day":1,"time":"2026-11-21T12:00"},
         "current_units":{"temperature_2m":"°C"}}
        """#
        let reading = WeatherParser.parse(Data(json.utf8))
        XCTAssertNotNil(reading)
        XCTAssertEqual(reading?.temperature ?? -1, 14.3, accuracy: 0.001)
        XCTAssertEqual(reading?.code, 2)
        XCTAssertEqual(reading?.isDay, true)
        XCTAssertEqual(reading?.unit, "°C")
        XCTAssertEqual(reading?.description, "Partly cloudy")
        XCTAssertNotNil(reading?.observedAt)
        let fractionalJSON = #"""
        {"current":{"temperature_2m":12.0,"weather_code":0,"is_day":0,"time":"2026-11-21T12:00:05.250Z"},
         "current_units":{"temperature_2m":"°C"}}
        """#
        XCTAssertNotNil(WeatherParser.parse(Data(fractionalJSON.utf8))?.observedAt)
        XCTAssertNil(WeatherParser.parse(Data("not json".utf8)))
        XCTAssertNil(WeatherParser.parse(Data(#"{"current":{}}"#.utf8)))
        XCTAssertEqual(WeatherParser.describe(code: 999), "Unknown conditions")
        XCTAssertEqual(WeatherParser.describe(code: 0), "Clear sky")
    }

    func testWeatherCacheIsBoundedAndExpires() {
        let t0 = Date(timeIntervalSince1970: 0)
        var cache = WeatherCache(maxEntries: 2, ttl: 60)
        let a = WeatherReading(temperature: 1, code: 0, isDay: true, unit: "°C", observedAt: nil)
        let b = WeatherReading(temperature: 2, code: 1, isDay: true, unit: "°C", observedAt: nil)
        let c = WeatherReading(temperature: 3, code: 2, isDay: false, unit: "°C", observedAt: nil)
        cache.store(a, for: "a", now: t0)
        cache.store(b, for: "b", now: t0.addingTimeInterval(1))
        XCTAssertEqual(cache.reading(for: "a", now: t0.addingTimeInterval(30)), a)
        cache.store(c, for: "c", now: t0.addingTimeInterval(2))
        XCTAssertNil(cache.reading(for: "a", now: t0.addingTimeInterval(2)), "oldest entry evicted")
        XCTAssertEqual(cache.reading(for: "c", now: t0.addingTimeInterval(2)), c)
        XCTAssertNil(cache.reading(for: "c", now: t0.addingTimeInterval(63)), "ttl expired")
    }

    // MARK: Calculator

    func testCalculatorPrecedenceAndErrors() {
        XCTAssertEqual(CalculatorEvaluator.result("2+3*4"), .success(14))
        XCTAssertEqual(CalculatorEvaluator.result("(2+3)*4"), .success(20))
        XCTAssertEqual(CalculatorEvaluator.result("-3+5"), .success(2))
        XCTAssertEqual(CalculatorEvaluator.result("2^3^2"), .success(512), "power is right-associative")
        XCTAssertEqual(CalculatorEvaluator.result("9/2"), .success(4.5))
        XCTAssertEqual(CalculatorEvaluator.result("50%"), .success(0.5))
        XCTAssertEqual(CalculatorEvaluator.result("2×3+1"), .success(7))

        XCTAssertEqual(CalculatorEvaluator.result(""), .failure(.empty))
        XCTAssertEqual(CalculatorEvaluator.result("10/0"), .failure(.divisionByZero))
        XCTAssertEqual(CalculatorEvaluator.result("2+"), .failure(.unexpectedToken))
        XCTAssertEqual(CalculatorEvaluator.result("(2+3"), .failure(.unmatchedParenthesis))
        XCTAssertEqual(CalculatorEvaluator.result("1$"), .failure(.invalidCharacter("$")))
        XCTAssertEqual(CalculatorDropletService.display(4.0), "4")
    }

    // MARK: Window snap

    func testSnapGeometryPartitionsTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let left = SnapGeometry.frame(for: .left, in: screen)
        let right = SnapGeometry.frame(for: .right, in: screen)
        XCTAssertEqual(left.origin.x, 8)
        XCTAssertEqual(left.size.width, 492)
        XCTAssertEqual(left.size.height, 784)
        XCTAssertEqual(right.origin.x, 500)
        XCTAssertEqual(right.maxX, 992)

        let topLeft = SnapGeometry.frame(for: .topLeft, in: screen)
        let bottomRight = SnapGeometry.frame(for: .bottomRight, in: screen)
        XCTAssertEqual(topLeft.size, CGSize(width: 492, height: 388))
        XCTAssertEqual(bottomRight.maxX, 992)
        XCTAssertEqual(bottomRight.maxY, 792)

        XCTAssertEqual(SnapGeometry.region(draggingTo: .left, at: CGPoint(x: 10, y: 10), in: screen), .topLeft)
        XCTAssertEqual(SnapGeometry.region(draggingTo: .left, at: CGPoint(x: 10, y: 400), in: screen), .left)
        XCTAssertEqual(SnapGeometry.region(draggingTo: .right, at: CGPoint(x: 990, y: 790), in: screen), .bottomRight)
        XCTAssertNil(SnapGeometry.region(draggingTo: .top, at: CGPoint(x: 500, y: 5), in: screen))
        XCTAssertEqual(SnapGeometry.edge(of: CGPoint(x: 5, y: 400), in: screen), .left)
    }

    // MARK: Speech

    func testSpeechUnavailableCopyIsHonest() {
        XCTAssertTrue(VoiceTranscribe.label(.unavailable).contains("isn't available"))
        XCTAssertTrue(VoiceTranscribe.label(.unavailable).contains("never sent to Apple"))
        XCTAssertTrue(VoiceTranscribe.label(.denied).contains("System Settings"))
        for status in SpeechAvailability.allCases {
            XCTAssertFalse(VoiceTranscribe.label(status).isEmpty)
        }
    }

    // MARK: Ring

    func testRingAnglesAndNearestItem() {
        XCTAssertEqual(RingGeometry.angles(count: 0), [])
        let angles = RingGeometry.angles(count: 4)
        XCTAssertEqual(angles, [-90, 0, 90, 180])
        let center = CGPoint(x: 100, y: 100)
        let points = (0..<4).compactMap { RingGeometry.point(index: $0, count: 4, radius: 50, center: center) }
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points[0].x, 100, accuracy: 0.001)
        XCTAssertEqual(points[0].y, 50, accuracy: 0.001, "first item sits at the top")
        XCTAssertEqual(RingGeometry.nearest(points: points, to: points[2], center: center), 2)
        XCTAssertNil(RingGeometry.nearest(points: points, to: center, center: center), "centre is not an item")
    }

    // MARK: Emoji

    func testEmojiSearchAndSkinTonesAreLocal() {
        XCTAssertFalse(EmojiCatalog.all.isEmpty)
        XCTAssertTrue(EmojiCatalog.search("").count == EmojiCatalog.all.count)
        XCTAssertTrue(EmojiCatalog.search("happy").contains { $0.emoji == "😀" })
        XCTAssertTrue(EmojiCatalog.search("thumbs up").contains { $0.emoji == "👍" })
        XCTAssertTrue(EmojiCatalog.search("zzzz-no-such-emoji").isEmpty)

        guard let thumb = EmojiCatalog.all.first(where: { $0.emoji == "👍" }),
              let grin = EmojiCatalog.all.first(where: { $0.emoji == "😀" }) else {
            return XCTFail("catalog fixtures missing")
        }
        XCTAssertTrue(EmojiCatalog.supportsSkinTone(thumb))
        XCTAssertFalse(EmojiCatalog.supportsSkinTone(grin))
        XCTAssertEqual(EmojiCatalog.applying(.dark, to: thumb), "👍\u{1F3FF}")
        XCTAssertEqual(EmojiCatalog.applying(.dark, to: grin), "😀")
    }

    // MARK: Translate

    func testTranslatePairValidationAndComingLaterLabel() {
        XCTAssertTrue(TranslateDroplet.isValidPair(from: "en", to: "fr"))
        XCTAssertFalse(TranslateDroplet.isValidPair(from: "en", to: "en"))
        XCTAssertFalse(TranslateDroplet.isValidPair(from: "en", to: "xx"))
        XCTAssertFalse(TranslateDroplet.isValidPair(from: " ", to: "fr"))
        XCTAssertEqual(TranslateDroplet.displayName(for: "ja"), "Japanese")
        XCTAssertFalse(TranslateDroplet.supportsOnDeviceTranslation(majorVersion: 14))
        XCTAssertTrue(TranslateDroplet.supportsOnDeviceTranslation(majorVersion: 15))
        let old = TranslateDroplet.availabilityLabel(majorVersion: 14)
        XCTAssertTrue(old.contains("Coming later"))
        XCTAssertTrue(old.contains("macOS 15"))
        XCTAssertFalse(TranslateDroplet.availabilityLabel(majorVersion: 15).contains("Coming later"))
    }

    @MainActor
    func testTranslateServiceExplainsItselfWithoutAModel() async {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.translate)
        let service = TranslateService(defaults: defaults)
        service.inputText = "hello"
        await service.translate()
        XCTAssertEqual(service.statusText, service.availabilityLabel)
        XCTAssertTrue(service.outputText.isEmpty, "never invent a translation")
    }

    // MARK: Camera

    func testCameraPicksBuiltInFrontWideAngle() {
        let external = CameraCandidate(uniqueID: "usb", isBuiltIn: false, position: .front, deviceType: "external")
        let builtInBack = CameraCandidate(uniqueID: "back", isBuiltIn: true, position: .back, deviceType: "wide")
        let builtInFront = CameraCandidate(uniqueID: "front", isBuiltIn: true, position: .front, deviceType: "AVCaptureDeviceTypeBuiltInTelephotoCamera")
        let wideFront = CameraCandidate(uniqueID: "wide", isBuiltIn: true, position: .front, deviceType: "AVCaptureDeviceTypeBuiltInWideAngleCamera")
        XCTAssertEqual(CameraSelection.pick([external, builtInBack, builtInFront, wideFront]), wideFront)
        XCTAssertEqual(CameraSelection.pick([external, builtInBack, builtInFront]), builtInFront)
        XCTAssertEqual(CameraSelection.pick([external, builtInBack]), builtInBack)
        XCTAssertEqual(CameraSelection.pick([external]), external)
        XCTAssertNil(CameraSelection.pick([]))
    }

    // MARK: Breather

    func testBreatherSchedulePausesForFocusAndClamps() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertNil(BreatherSchedule.next(from: now, intervalMinutes: 30, focusActive: true))
        XCTAssertEqual(BreatherSchedule.next(from: now, intervalMinutes: 30, focusActive: false),
                       now.addingTimeInterval(1800))
        XCTAssertEqual(BreatherSchedule.clampedInterval(0), 1)
        XCTAssertEqual(BreatherSchedule.clampedInterval(9999), 240)
        XCTAssertTrue(BreatherSchedule.statusText(intervalMinutes: 30, focusActive: true,
                                                  nextDate: nil, now: now).contains("Paused while a Focus is on."))
    }

    @MainActor
    func testBreatherServiceTracksTheEnableKey() {
        let defaults = TestDefaults.make().defaults
        let service = BreatherService(defaults: defaults)
        service.settingsChanged()
        XCTAssertNil(service.nextReminder)
        defaults.set(true, forKey: DropletKeys.breather)
        defaults.set(45, forKey: DropletKeys.breatherInterval)
        service.settingsChanged()
        XCTAssertEqual(service.intervalMinutes, 45)
        XCTAssertNotNil(service.nextReminder)
        service.stop()
    }

    // MARK: Registry / store contract

    @MainActor
    func testEveryCapabilityHasAUniqueKeyAndAnHonestSummary() {
        let capabilities = DropletRegistry.capabilities
        XCTAssertEqual(capabilities.count, 10)
        XCTAssertEqual(Set(capabilities.map(\.storeName)).count, capabilities.count)
        XCTAssertEqual(Set(capabilities.map(\.settingsKey)).count, capabilities.count)
        for capability in capabilities {
            XCTAssertFalse(capability.title.isEmpty)
            XCTAssertFalse(capability.summary.isEmpty, capability.storeName)
            XCTAssertFalse(capability.symbol.isEmpty)
            if capability.permissionRequirement != nil {
                XCTAssertFalse(capability.permissionRequirement!.explanation.isEmpty, capability.storeName)
            }
        }
        XCTAssertEqual(DropletRegistry.capability(for: "Window Snap")?.permissionRequirement, .accessibility)
        XCTAssertNil(DropletRegistry.capability(for: "Calculator")?.permissionRequirement)
        if !TranslateDroplet.supportsOnDeviceTranslation(majorVersion: TranslateDroplet.currentMajorVersion) {
            XCTAssertTrue(DropletRegistry.capability(for: "Translate")?.summary.contains("Coming later") == true)
        }
    }

    func testWindowSnapRejectsInvalidFramesAndNonFiniteGap() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let left = SnapGeometry.frame(for: .left, in: screen, gap: .nan)
        XCTAssertEqual(left, CGRect(x: 0, y: 0, width: 500, height: 800))
        XCTAssertEqual(SnapGeometry.fullFrame(in: screen, gap: .infinity), screen)
        XCTAssertTrue(WindowSnapDropletService.isValidPlacementFrame(left))
        XCTAssertFalse(WindowSnapDropletService.isValidPlacementFrame(.zero))
        XCTAssertFalse(WindowSnapDropletService.isValidPlacementFrame(CGRect(x: 0, y: 0, width: -10, height: 100)))
        XCTAssertFalse(WindowSnapDropletService.isValidPlacementFrame(CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)))
        XCTAssertFalse(WindowSnapDropletService.isValidPlacementFrame(CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100)))
    }

    @MainActor
    func testTranslateInvalidPairReportsErrorWithoutOutput() async {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.translate)
        let service = TranslateService(defaults: defaults)
        service.sourceLanguage = "en"
        service.targetLanguage = "en"
        service.inputText = "hello"
        await service.translate()
        XCTAssertTrue(service.outputText.isEmpty)
        XCTAssertEqual(service.statusText, L10n.s("Pick two different supported languages."))
    }
}
