import AppKit
import SwiftUI

struct CalculatorKey: Hashable, Identifiable {
    enum Role: Hashable {
        case digit
        case decimal
        case operation
        case grouping
        case clear
    }

    let glyph: String
    let input: String?
    let role: Role

    var id: String { glyph }
}

enum CalculatorDisplayLayout {
    static let height: CGFloat = 84
    static let labelWidth: CGFloat = 62
    static let labelSpacing: CGFloat = 8

    enum ResultPlan: Equatable {
        case largeSingleLine
        case compactSingleLine
        case compactMultiline

        var fontSize: CGFloat {
            switch self {
            case .largeSingleLine: 26
            case .compactSingleLine, .compactMultiline: 19
            }
        }

        var lineLimit: Int {
            switch self {
            case .largeSingleLine, .compactSingleLine: 1
            case .compactMultiline: 2
            }
        }

        var minimumScale: CGFloat {
            switch self {
            case .largeSingleLine, .compactSingleLine: 0.85
            case .compactMultiline: 0.65
            }
        }
    }

    static func resultPlan(for text: String, width: CGFloat, hasError: Bool) -> ResultPlan {
        guard !hasError else { return .compactSingleLine }
        if measuredWidth(text, size: ResultPlan.largeSingleLine.fontSize) <= width { return .largeSingleLine }
        if measuredWidth(text, size: ResultPlan.compactSingleLine.fontSize) <= width { return .compactSingleLine }
        return .compactMultiline
    }

    static func measuredWidth(_ text: String, size: CGFloat) -> CGFloat {
        DroppyFonts.register()
        let family = size >= 13.5 ? DroppyFonts.Family.interTight.rawValue : DroppyFonts.Family.inter.rawValue
        let weightAxis = 0x7767_6874
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .variation: [NSNumber(value: weightAxis): NSNumber(value: 600)],
        ])
        let font = NSFont(descriptor: descriptor, size: size).flatMap { $0.familyName == family ? $0 : nil }
            ?? NSFont.systemFont(ofSize: size, weight: .semibold)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        return ceil(width * 1.04) + 1
    }
}

struct CalculatorDropletView: View {
    @ObservedObject var service: CalculatorDropletService

    static let keyRows: [[CalculatorKey]] = [
        [CalculatorKey(glyph: "AC", input: nil, role: .clear),
         CalculatorKey(glyph: "(", input: "(", role: .grouping),
         CalculatorKey(glyph: ")", input: ")", role: .grouping),
         CalculatorKey(glyph: "%", input: "%", role: .operation)],
        [CalculatorKey(glyph: "7", input: "7", role: .digit),
         CalculatorKey(glyph: "8", input: "8", role: .digit),
         CalculatorKey(glyph: "9", input: "9", role: .digit),
         CalculatorKey(glyph: "÷", input: "/", role: .operation)],
        [CalculatorKey(glyph: "4", input: "4", role: .digit),
         CalculatorKey(glyph: "5", input: "5", role: .digit),
         CalculatorKey(glyph: "6", input: "6", role: .digit),
         CalculatorKey(glyph: "×", input: "*", role: .operation)],
        [CalculatorKey(glyph: "1", input: "1", role: .digit),
         CalculatorKey(glyph: "2", input: "2", role: .digit),
         CalculatorKey(glyph: "3", input: "3", role: .digit),
         CalculatorKey(glyph: "−", input: "-", role: .operation)],
        [CalculatorKey(glyph: "0", input: "0", role: .digit),
         CalculatorKey(glyph: ".", input: ".", role: .decimal),
         CalculatorKey(glyph: "^", input: "^", role: .operation),
         CalculatorKey(glyph: "+", input: "+", role: .operation)],
    ]

    var body: some View {
        DropletHostView(title: L10n.s("Calculator"), symbol: "equal.circle.fill", subtitle: L10n.s("Safe, no code evaluation · result updates as you press keys")) {
            VStack(spacing: 8) {
                display
                keypad
            }
        }
    }

    private var display: some View {
        GeometryReader { proxy in
            let valueWidth = max(1, proxy.size.width - CalculatorDisplayLayout.labelWidth - CalculatorDisplayLayout.labelSpacing)
            VStack(spacing: 5) {
                displayRow(
                    label: L10n.s("Expression"),
                    value: expressionAccessibilityValue
                ) {
                    expressionContent
                }
                displayRow(
                    label: L10n.s("Live result"),
                    value: resultAccessibilityValue
                ) {
                    resultContent(width: valueWidth)
                }
                if let error = service.error {
                    errorRow(error)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .frame(height: CalculatorDisplayLayout.height)
    }

    private var expressionAccessibilityValue: String {
        Self.expressionAccessibilityValue(for: service.expression)
    }

    private var resultAccessibilityValue: String {
        Self.resultAccessibilityValue(resultText: service.resultText, error: service.error)
    }

    static func expressionAccessibilityValue(for expression: String) -> String {
        expression.isEmpty ? L10n.s("Empty") : expression
    }

    static func resultAccessibilityValue(resultText: String, error: CalculatorError?) -> String {
        error == nil ? resultText : L10n.s("No current result")
    }

    @ViewBuilder
    private var expressionContent: some View {
        if service.expression.isEmpty {
            Text(L10n.s("Tap the keypad"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            Text(service.expression)
                .font(DroppyUI.number(12))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .truncationMode(.middle)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func resultContent(width: CGFloat) -> some View {
        let plan = CalculatorDisplayLayout.resultPlan(for: service.resultText, width: width, hasError: service.error != nil)
        return Text(service.resultText)
            .font(DroppyUI.number(plan.fontSize, .semibold))
            .foregroundStyle(service.error == nil ? DroppyUI.text : DroppyUI.textTertiary)
            .lineLimit(plan.lineLimit)
            .minimumScaleFactor(plan.minimumScale)
            .truncationMode(.middle)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func errorRow(_ error: CalculatorError) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DroppyUI.captionFont(.semibold))
            Text(error.message)
                .font(DroppyUI.captionFont())
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(DroppyUI.danger)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.f("Calculator error: %@", error.message))
    }

    private func displayRow<Content: View>(label: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: CalculatorDisplayLayout.labelSpacing) {
            Text(label)
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(2)
                .frame(width: CalculatorDisplayLayout.labelWidth, alignment: .leading)
                .padding(.top, 1)
            content()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private var keypad: some View {
        VStack(spacing: 5) {
            ForEach(Self.keyRows, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(row) { key in
                        keyButton(key)
                    }
                }
            }
        }
    }

    private func keyButton(_ key: CalculatorKey) -> some View {
        Button { Self.press(key, into: service) } label: {
            ZStack {
                if key.role == .operation {
                    Circle()
                        .fill(DroppyUI.accent.opacity(0.14))
                        .overlay {
                            Circle()
                                .strokeBorder(DroppyUI.accent.opacity(0.58), lineWidth: 1)
                        }
                        .clipShape(Circle())
                        .frame(width: 25, height: 25)
                } else if key.role == .clear {
                    Capsule()
                        .fill(DroppyUI.danger.opacity(0.12))
                        .overlay {
                            Capsule()
                                .strokeBorder(DroppyUI.danger.opacity(0.58), lineWidth: 1)
                        }
                        .clipShape(Capsule())
                        .frame(width: 38, height: 23)
                }
                Text(key.glyph)
                    .font(keyFont(for: key))
                    .foregroundStyle(keyForeground(for: key))
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .help(Self.accessibilityName(for: key))
        .accessibilityLabel(Text(Self.accessibilityName(for: key)))
    }

    private func keyFont(for key: CalculatorKey) -> Font {
        switch key.role {
        case .operation: DroppyUI.titleFont(.bold)
        case .clear: DroppyUI.bodyFont(.heavy)
        case .grouping: DroppyUI.emphasisFont(.semibold)
        case .digit, .decimal: DroppyUI.emphasisFont(.semibold)
        }
    }

    private func keyForeground(for key: CalculatorKey) -> Color {
        switch key.role {
        case .operation: DroppyUI.accent
        case .clear: DroppyUI.danger
        case .grouping: DroppyUI.textSecondary
        case .digit, .decimal: DroppyUI.text
        }
    }

    static func press(_ key: CalculatorKey, into service: CalculatorDropletService) {
        if let input = key.input {
            service.press(input)
        } else {
            service.clear()
        }
    }

    static func accessibilityName(for key: CalculatorKey) -> String {
        let name = accessibilityKey(for: key)
        return name == key.glyph ? name : L10n.s(name)
    }

    static func accessibilityKey(for key: CalculatorKey) -> String {
        switch key.glyph {
        case "AC": "Clear all"
        case "(": "Left parenthesis"
        case ")": "Right parenthesis"
        case "%": "Percent"
        case "÷": "Divide"
        case "×": "Multiply"
        case "−": "Minus"
        case "+": "Plus"
        case "^": "Power operator"
        case ".": "Decimal point"
        default: key.glyph
        }
    }
}
