import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class CalculatorDropletUsabilityTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    private struct SyntheticFixture {
        let id: String
        let expression: String?
    }

    private let fixtures: [SyntheticFixture] = [
        SyntheticFixture(id: "idle", expression: nil),
        SyntheticFixture(id: "representative", expression: "2+3*4"),
        SyntheticFixture(id: "long-expression", expression: "123456789+987654321+456789123+789123456+321654987"),
        SyntheticFixture(id: "long-result", expression: "2^100"),
        SyntheticFixture(id: "incomplete", expression: "2+"),
        SyntheticFixture(id: "unmatched-parenthesis", expression: "(2+3"),
    ]

    func testKeyMatrixPositionsAndInputMappingsAreUnchanged() {
        let rows = CalculatorDropletView.keyRows
        XCTAssertEqual(rows.map { $0.map(\.glyph) }, [
            ["AC", "(", ")", "%"],
            ["7", "8", "9", "÷"],
            ["4", "5", "6", "×"],
            ["1", "2", "3", "−"],
            ["0", ".", "^", "+"],
        ])
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows.allSatisfy { $0.count == 4 })

        let keys = rows.flatMap { $0 }
        func key(_ glyph: String) -> CalculatorKey {
            keys.first(where: { $0.glyph == glyph })!
        }
        XCTAssertNil(key("AC").input)
        XCTAssertEqual(key("(").input, "(")
        XCTAssertEqual(key(")").input, ")")
        XCTAssertEqual(key("%").input, "%")
        XCTAssertEqual(key("÷").input, "/")
        XCTAssertEqual(key("×").input, "*")
        XCTAssertEqual(key("−").input, "-")
        XCTAssertEqual(key("+").input, "+")
        XCTAssertEqual(key("^").input, "^")
        XCTAssertEqual(key(".").input, ".")
        for digit in 0...9 {
            XCTAssertEqual(key(String(digit)).input, String(digit))
        }
        XCTAssertEqual(Set(keys.map(\.glyph)).count, 20)
        XCTAssertFalse(keys.contains { $0.glyph == "=" })
    }

    func testEveryKeyPressProducesExistingServiceInputAndClearBehavior() {
        let service = CalculatorDropletService(defaults: TestDefaults.make().defaults)
        let keys = CalculatorDropletView.keyRows.flatMap { $0 }
        for key in keys where key.input != nil {
            service.clear()
            CalculatorDropletView.press(key, into: service)
            XCTAssertEqual(service.expression, key.input, key.glyph)
        }

        service.expression = "12+3"
        service.recompute()
        let clear = keys.first { $0.glyph == "AC" }!
        CalculatorDropletView.press(clear, into: service)
        XCTAssertEqual(service.expression, "")
        XCTAssertEqual(service.resultText, "0")
        XCTAssertNil(service.error)
    }

    func testLiveResultErrorFormattingAndClearSemanticsAreUnchanged() {
        let service = CalculatorDropletService(defaults: TestDefaults.make().defaults)
        service.press("2")
        XCTAssertEqual(service.resultText, "2")
        XCTAssertNil(service.error)
        service.press("+")
        XCTAssertEqual(service.resultText, "—")
        XCTAssertEqual(service.error, .unexpectedToken)
        service.press("3")
        XCTAssertEqual(service.resultText, "5")
        XCTAssertNil(service.error)
        service.press("*")
        XCTAssertEqual(service.resultText, "—")
        XCTAssertEqual(service.error, .unexpectedToken)
        service.press("4")
        XCTAssertEqual(service.resultText, "14")
        XCTAssertNil(service.error)

        service.clear()
        service.press("1")
        service.backspace()
        XCTAssertEqual(service.expression, "")
        XCTAssertEqual(service.resultText, "—")
        XCTAssertEqual(service.error, .empty)
        service.clear()
        XCTAssertEqual(service.resultText, "0")
        XCTAssertNil(service.error)

        XCTAssertEqual(CalculatorEvaluator.result("2+3*4"), .success(14))
        XCTAssertEqual(CalculatorEvaluator.result("2^3^2"), .success(512))
        let deepPower = Array(repeating: "2", count: 160).joined(separator: "^")
        XCTAssertEqual(CalculatorEvaluator.result(deepPower), .failure(.unexpectedToken))
        XCTAssertEqual(CalculatorEvaluator.result("10/0"), .failure(.divisionByZero))
        XCTAssertEqual(CalculatorEvaluator.result("(2+3"), .failure(.unmatchedParenthesis))
        XCTAssertEqual(CalculatorDropletService.display(4.0), "4")
    }

    func testAccessibilityNamesUsePreciseKeysAndExactDisplayValues() {
        let keys = CalculatorDropletView.keyRows.flatMap { $0 }
        func accessibilityKey(_ glyph: String) -> String {
            CalculatorDropletView.accessibilityKey(for: keys.first { $0.glyph == glyph }!)
        }
        let expected: [String: String] = [
            "AC": "Clear all",
            "(": "Left parenthesis",
            ")": "Right parenthesis",
            "%": "Percent",
            "÷": "Divide",
            "×": "Multiply",
            "−": "Minus",
            "+": "Plus",
            "^": "Power operator",
            ".": "Decimal point",
        ]
        for (glyph, name) in expected {
            XCTAssertEqual(accessibilityKey(glyph), name)
        }
        for digit in 0...9 {
            XCTAssertEqual(accessibilityKey(String(digit)), String(digit))
        }

        let expression = "123456789+987654321+456789123+789123456+321654987"
        XCTAssertEqual(CalculatorDropletView.expressionAccessibilityValue(for: expression), expression)
        XCTAssertFalse(CalculatorDropletView.expressionAccessibilityValue(for: "").isEmpty)
        let longResult = CalculatorDropletService.display(pow(2.0, 100.0))
        XCTAssertEqual(CalculatorDropletView.resultAccessibilityValue(resultText: longResult, error: nil), longResult)
        XCTAssertNotEqual(CalculatorDropletView.resultAccessibilityValue(resultText: "—", error: .unexpectedToken), "—")
    }

    func testPortugueseCalculatorStringsAreInCatalog() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let catalogURL = root.appendingPathComponent("Sources/DroppyApp/Resources/Localizable.xcstrings")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        let strings = try XCTUnwrap(object?["strings"] as? [String: Any])
        let expected: [String: String] = [
            "Calculator error: %@": "Erro da calculadora: %@",
            "Clear all": "Limpar tudo",
            "Decimal point": "Ponto decimal",
            "Divide": "Dividir",
            "Empty": "Vazio",
            "Expression": "Expressão",
            "Left parenthesis": "Parêntese esquerdo",
            "Live result": "Resultado em direto",
            "Minus": "Menos",
            "Multiply": "Multiplicar",
            "No current result": "Sem resultado atual",
            "Percent": "Percentagem",
            "Plus": "Mais",
            "Power operator": "Operador de potência",
            "Right parenthesis": "Parêntese direito",
            "Safe, no code evaluation · result updates as you press keys": "Segura, sem avaliação de código · o resultado é atualizado ao premir as teclas",
            "Tap the keypad": "Prima uma tecla",
        ]
        for (key, portuguese) in expected {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            let pt = try XCTUnwrap(localizations["pt-PT"] as? [String: Any], key)
            let unit = try XCTUnwrap(pt["stringUnit"] as? [String: Any], key)
            XCTAssertEqual(unit["value"] as? String, portuguese, key)
        }
    }

    func testDisplayLayoutPlansForCompactAndHostWidths() {
        let compactValueWidth: CGFloat = 226
        let hostValueWidth: CGFloat = 338
        XCTAssertEqual(CalculatorDisplayLayout.resultPlan(for: "14", width: compactValueWidth, hasError: false), .largeSingleLine)
        XCTAssertEqual(CalculatorDisplayLayout.resultPlan(for: "2686374876", width: compactValueWidth, hasError: false), .largeSingleLine)
        XCTAssertEqual(CalculatorDisplayLayout.resultPlan(for: "123456789012345", width: compactValueWidth, hasError: false), .compactSingleLine)
        let longResult = CalculatorDropletService.display(pow(2.0, 100.0))
        XCTAssertEqual(CalculatorDisplayLayout.resultPlan(for: longResult, width: compactValueWidth, hasError: false), .compactMultiline)
        XCTAssertEqual(CalculatorDisplayLayout.resultPlan(for: longResult, width: hostValueWidth, hasError: false), .compactMultiline)
        XCTAssertEqual(CalculatorDisplayLayout.resultPlan(for: "—", width: compactValueWidth, hasError: true), .compactSingleLine)
        XCTAssertEqual(CalculatorDisplayLayout.ResultPlan.largeSingleLine.lineLimit, 1)
        XCTAssertEqual(CalculatorDisplayLayout.ResultPlan.compactSingleLine.lineLimit, 1)
        XCTAssertEqual(CalculatorDisplayLayout.ResultPlan.compactMultiline.lineLimit, 2)
        XCTAssertEqual(CalculatorDisplayLayout.height, 84)
    }

    func testRenderSyntheticFixturesWhenRequested() throws {
        guard let shotDirectory = ProcessInfo.processInfo.environment["DROPPY_CALCULATOR_SHOT_DIR"],
              let language = ProcessInfo.processInfo.environment["DROPPY_CALCULATOR_LANGUAGE"] else { return }
        XCTAssertTrue(["en", "pt-PT"].contains(language))

        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[SettingsKey.language] = language
        arguments["AppleLanguages"] = [language]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        let directory = URL(fileURLWithPath: shotDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for fixture in fixtures {
            for host in [(name: "w320", outer: 320.0, content: 320.0, padded: false),
                         (name: "w460-host", outer: 460.0, content: 432.0, padded: true)] {
                let service = CalculatorDropletService(defaults: TestDefaults.make().defaults)
                if let expression = fixture.expression {
                    service.expression = expression
                    service.recompute()
                }
                let view = hostSurface(service: service, outerWidth: host.outer, contentWidth: host.content, hostPadding: host.padded)
                let name = "calculator-\(language)-\(host.name)-\(fixture.id).png"
                try render(view, size: CGSize(width: host.outer, height: 380), to: directory.appendingPathComponent(name))
            }
        }
    }

    private func hostSurface(service: CalculatorDropletService, outerWidth: CGFloat, contentWidth: CGFloat, hostPadding: Bool) -> some View {
        ZStack(alignment: .top) {
            DroppyUI.window
            CalculatorDropletView(service: service)
                .frame(width: contentWidth)
                .padding(.top, hostPadding ? 14 : 0)
        }
        .frame(width: outerWidth, height: 380)
        .environment(\.colorScheme, .dark)
    }

    private func render<V: View>(_ view: V, size: CGSize, to url: URL) throws {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)

        for _ in 0..<5 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
        window.orderOut(nil)
    }
}
