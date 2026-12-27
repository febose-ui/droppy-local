import AppKit
import QuartzCore
import SwiftUI

// MARK: - Lightweight native-accurate Settings controls
//
// AppKit's `NSSwitch` and `NSButton(.checkbox)` each cost several milliseconds
// to instantiate inside SwiftUI's Settings panes. These lightweight `NSControl`
// subclasses draw the same native proportions, respect Reduce Motion, Increase
// Contrast, and Dynamic Type, participate directly in AppKit's key-view loop
// and exterior focus ring, and expose standard AX roles/values/actions without
// spawning per-control timers.

struct DroppySwitchRepresentable: NSViewRepresentable {
    @Binding var isOn: Bool
    var width: CGFloat = 28
    var height: CGFloat = 16
    var accessibilityLabel: String?

    final class Coordinator {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }
    }

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    func makeNSView(context: Context) -> DroppySwitchControl {
        let control = DroppySwitchControl(width: width, height: height)
        control.accessibilityTitle = accessibilityLabel
        control.isEnabled = context.environment.isEnabled
        control.setOn(isOn, animated: false)
        let coordinator = context.coordinator
        control.onToggle = { next in
            coordinator.isOn.wrappedValue = next
            return coordinator.isOn.wrappedValue
        }
        return control
    }

    func updateNSView(_ control: DroppySwitchControl, context: Context) {
        context.coordinator.isOn = $isOn
        control.accessibilityTitle = accessibilityLabel
        control.isEnabled = context.environment.isEnabled
        control.setOn(isOn, animated: true)
    }
}

final class DroppySwitchControl: NSControl {
    var onToggle: ((Bool) -> Bool)?

    var accessibilityTitle: String? {
        didSet {
            guard accessibilityTitle != oldValue else { return }
            setAccessibilityTitle(accessibilityTitle)
        }
    }

    private(set) var isOn = false

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            alphaValue = isEnabled ? 1 : 0.45
            setAccessibilityEnabled(isEnabled)
        }
    }

    private let controlWidth: CGFloat
    private let controlHeight: CGFloat
    private let trackLayer = CALayer()
    private let knobLayer = CALayer()
    private var pressedInside = false

    init(width: CGFloat, height: CGFloat) {
        controlWidth = width
        controlHeight = height
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        setAccessibilityValue(NSNumber(value: 0))

        trackLayer.frame = CGRect(x: 0.5, y: 0.5, width: width - 1, height: height - 1)
        trackLayer.cornerRadius = (height - 1) / 2
        trackLayer.cornerCurve = .continuous

        let inset: CGFloat = 1.5
        let diameter = height - inset * 2
        knobLayer.cornerRadius = diameter / 2
        knobLayer.backgroundColor = NSColor.white.cgColor
        knobLayer.shadowColor = NSColor.black.cgColor
        knobLayer.shadowOpacity = 0.25
        knobLayer.shadowRadius = 1.5
        knobLayer.shadowOffset = CGSize(width: 0, height: -0.75)

        layer?.addSublayer(trackLayer)
        layer?.addSublayer(knobLayer)
        updateLayers(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override var intrinsicContentSize: NSSize { NSSize(width: controlWidth, height: controlHeight) }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func isAccessibilityElement() -> Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .exterior }
        set {}
    }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(
            roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5),
            xRadius: controlHeight / 2 + 1.5,
            yRadius: controlHeight / 2 + 1.5
        ).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayers(animated: false)
    }

    func setOn(_ newValue: Bool, animated: Bool) {
        guard newValue != isOn else { return }
        isOn = newValue
        setAccessibilityValue(NSNumber(value: isOn ? 1 : 0))
        updateLayers(animated: animated)
    }

    private func updateLayers(animated: Bool) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let offFill = (dark ? NSColor.white : NSColor.black)
            .withAlphaComponent(increasedContrast ? 0.30 : 0.18)
        let onFill = NSColor.controlAccentColor
        let borderColor = (dark ? NSColor.white : NSColor.black)
            .withAlphaComponent(isOn ? (increasedContrast ? 0.45 : 0.0) : (increasedContrast ? 0.55 : 0.16))

        let inset: CGFloat = 1.5
        let diameter = controlHeight - inset * 2
        let travel = controlWidth - inset * 2 - diameter
        let knobFrame = CGRect(
            x: inset + (isOn ? travel : 0),
            y: inset,
            width: diameter,
            height: diameter
        )

        CATransaction.begin()
        CATransaction.setDisableActions(!animated || reduceMotion)
        CATransaction.setAnimationDuration(0.16)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        trackLayer.backgroundColor = (isOn ? onFill : offFill).cgColor
        trackLayer.borderColor = borderColor.cgColor
        trackLayer.borderWidth = isOn ? (increasedContrast ? 1.0 : 0) : (increasedContrast ? 1.0 : 0.5)
        knobLayer.frame = knobFrame
        knobLayer.shadowOpacity = pressedInside ? 0.36 : 0.25
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        pressedInside = true
        updateLayers(animated: false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        pressedInside = NotchPanel.pointerHolds(convert(event.locationInWindow, from: nil), frame: bounds, margin: 2)
        updateLayers(animated: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = NotchPanel.pointerHolds(convert(event.locationInWindow, from: nil), frame: bounds, margin: 2)
        pressedInside = false
        if inside {
            toggleFromUser()
        } else {
            updateLayers(animated: false)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else { super.keyDown(with: event); return }
        if event.keyCode == 49 || event.keyCode == 36 {
            toggleFromUser()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        toggleFromUser()
        return true
    }

    private func toggleFromUser() {
        let proposed = !isOn
        let resolved = onToggle?(proposed) ?? proposed
        setOn(resolved, animated: true)
    }
}

struct DroppyCheckboxRepresentable: NSViewRepresentable {
    let title: String
    @Binding var isOn: Bool

    final class Coordinator {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }
    }

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    func makeNSView(context: Context) -> DroppyCheckboxControl {
        let control = DroppyCheckboxControl(title: title)
        control.typeScale = DroppyUI.typeScale
        control.isEnabled = context.environment.isEnabled
        control.isOn = isOn
        let coordinator = context.coordinator
        control.onToggle = { next in
            coordinator.isOn.wrappedValue = next
            return coordinator.isOn.wrappedValue
        }
        return control
    }

    func updateNSView(_ control: DroppyCheckboxControl, context: Context) {
        context.coordinator.isOn = $isOn
        control.title = title
        control.typeScale = DroppyUI.typeScale
        control.isEnabled = context.environment.isEnabled
        control.isOn = isOn
    }
}

final class DroppyCheckboxControl: NSControl {
    static let boxSize: CGFloat = 14
    private static let labelSpacing: CGFloat = 7

    var onToggle: ((Bool) -> Bool)?

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            setAccessibilityValue(NSNumber(value: isOn ? 1 : 0))
            needsDisplay = true
        }
    }

    var title: String {
        didSet {
            guard title != oldValue else { return }
            setAccessibilityTitle(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    var typeScale: CGFloat = DroppyUI.typeScale {
        didSet {
            guard typeScale != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            alphaValue = isEnabled ? 1 : 0.45
            setAccessibilityEnabled(isEnabled)
        }
    }

    private var pressedInside = false

    init(title: String) {
        self.title = title
        super.init(frame: NSRect(x: 0, y: 0, width: Self.boxSize, height: 18))
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityTitle(title)
        setAccessibilityValue(NSNumber(value: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    private var labelFont: NSFont {
        DroppyFonts.nsFont(
            .inter,
            size: DroppyUI.snappedTextSize(DroppyUI.TextSize.emphasis) * typeScale,
            weight: .regular
        )
    }

    private var textSize: NSSize {
        (title as NSString).size(withAttributes: [.font: labelFont])
    }

    override var intrinsicContentSize: NSSize {
        let text = textSize
        return NSSize(
            width: ceil(Self.boxSize + Self.labelSpacing + text.width + 2),
            height: max(18, ceil(text.height + 3))
        )
    }

    override var acceptsFirstResponder: Bool { isEnabled }
    override func isAccessibilityElement() -> Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .exterior }
        set {}
    }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5), xRadius: 5, yRadius: 5).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(
            x: 0.5,
            y: (bounds.height - Self.boxSize) / 2,
            width: Self.boxSize - 1,
            height: Self.boxSize - 1
        )
        let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

        if isOn {
            NSColor.controlAccentColor.setFill()
            path.fill()
            if increasedContrast {
                NSColor.white.withAlphaComponent(0.6).setStroke()
                path.lineWidth = 1
                path.stroke()
            }
            let check = NSBezierPath()
            check.move(to: NSPoint(x: box.minX + 2.6, y: box.midY - 0.1))
            check.line(to: NSPoint(x: box.minX + 5.2, y: box.minY + 2.8))
            check.line(to: NSPoint(x: box.maxX - 2.3, y: box.maxY - 2.6))
            check.lineWidth = 1.85
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
        } else {
            let fillAlpha: CGFloat = pressedInside ? 0.18 : (dark ? 0.10 : 0.06)
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(fillAlpha).setFill()
            path.fill()
            (dark ? NSColor.white : NSColor.black)
                .withAlphaComponent(increasedContrast ? 0.55 : 0.22)
                .setStroke()
            path.lineWidth = increasedContrast ? 1 : 0.5
            path.stroke()
        }

        let text = textSize
        let textOrigin = NSPoint(
            x: Self.boxSize + Self.labelSpacing,
            y: (bounds.height - text.height) / 2
        )
        (title as NSString).draw(at: textOrigin, withAttributes: [
            .font: labelFont,
            .foregroundColor: dark ? NSColor.white : NSColor.labelColor,
        ])
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        pressedInside = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        pressedInside = bounds.contains(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressedInside = false
        if inside {
            toggleFromUser()
        }
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else { super.keyDown(with: event); return }
        if event.keyCode == 49 || event.keyCode == 36 {
            toggleFromUser()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        toggleFromUser()
        return true
    }

    private func toggleFromUser() {
        let proposed = !isOn
        isOn = onToggle?(proposed) ?? proposed
    }
}
