import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DropRecipeReceiptTextSurface: NSViewRepresentable {
    let content: String
    let focusedRow: DropRecipeBatchReceipt.Row?
    let format: DropRecipeReceiptFormat

    final class Coordinator {
        var content: String?
        var focusKey: String?
        var format: DropRecipeReceiptFormat?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let focusKey = focusedRow.map { "\($0.kind.rawValue):\($0.key)" }
        guard context.coordinator.content != content
            || context.coordinator.focusKey != focusKey
            || context.coordinator.format != format else { return }

        let attributed = NSMutableAttributedString(string: content, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ])
        var targetRange: NSRange?
        if let focusedRow,
           let lineRange = DropRecipeReceiptRowLocator.lineRange(in: content, row: focusedRow, format: format) {
            let range = NSRange(lineRange, in: content)
            attributed.addAttributes([
                .backgroundColor: NSColor.systemTeal.withAlphaComponent(0.28),
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: NSColor.systemTeal,
            ], range: range)
            targetRange = range
        }
        textView.textStorage?.setAttributedString(attributed)
        context.coordinator.content = content
        context.coordinator.focusKey = focusKey
        context.coordinator.format = format

        if let targetRange {
            scroll(textView, to: targetRange)
        }
    }

    private func scroll(_ textView: NSTextView, to range: NSRange) {
        DispatchQueue.main.async { [weak textView] in
            guard let textView, let container = textView.textContainer else { return }
            textView.layoutManager?.ensureLayout(for: container)
            textView.scrollRangeToVisible(range)
        }
    }
}
