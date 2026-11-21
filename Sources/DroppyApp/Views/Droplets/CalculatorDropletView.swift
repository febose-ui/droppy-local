import SwiftUI

struct CalculatorDropletView: View {
    @ObservedObject var service: CalculatorDropletService

    private let rows: [[String]] = [
        ["C", "(", ")", "%"],
        ["7", "8", "9", "÷"],
        ["4", "5", "6", "×"],
        ["1", "2", "3", "−"],
        ["0", ".", "^", "+"],
    ]

    var body: some View {
        DropletHostView(title: L10n.s("Calculator"), symbol: "equal.circle.fill", subtitle: L10n.s("Safe, no code evaluation")) {
            VStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(service.expression.isEmpty ? " " : service.expression)
                        .font(DroppyUI.number(12))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                    Text(service.resultText)
                        .font(DroppyUI.number(26, .semibold))
                        .foregroundStyle(service.error == nil ? DroppyUI.text : DroppyUI.test)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: 54)

                if let error = service.error {
                    Text(error.message)
                        .font(DroppyUI.font(10))
                        .foregroundStyle(DroppyUI.test)
                }

                VStack(spacing: 5) {
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(row, id: \.self) { key in
                                Button { press(key) } label: {
                                    Text(key)
                                        .font(DroppyUI.font(13, .semibold))
                                        .foregroundStyle(key == "C" ? DroppyUI.test : DroppyUI.text)
                                        .frame(maxWidth: .infinity, minHeight: 32)
                                        .background(Color.white.opacity(0.06),
                                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(DroppyPressStyle())
                            }
                        }
                    }
                }
            }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "C": service.clear()
        case "÷": service.press("/")
        case "×": service.press("*")
        case "−": service.press("-")
        default: service.press(key)
        }
    }
}
