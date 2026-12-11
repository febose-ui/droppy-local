import SwiftUI

// MARK: - Controls
//
// The island's button, toggle and hover looks. Type, colour and spacing come
// from the tokens; these are the shapes that use them.

// MARK: - Controls

struct DroppyButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Kind { case primary, glass, ghost }

    var kind: Kind = .glass
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DroppyUI.font(compact ? 11.5 : 12.5, .semibold))
            .foregroundStyle(kind == .primary ? Color.white : DroppyUI.text)
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 6 : 9)
            .background {
                Capsule(style: .continuous)
                    .fill(background)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(kind == .primary ? .clear : DroppyUI.strokeStrong, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }

    private var background: AnyShapeStyle {
        switch kind {
        case .primary:
            AnyShapeStyle(LinearGradient(colors: [DroppyUI.blue, Color(hex: "#3A40F0")], startPoint: .top, endPoint: .bottom))
        case .glass:
            AnyShapeStyle(Color.white.opacity(0.07))
        case .ghost:
            AnyShapeStyle(Color.clear)
        }
    }
}

/// A compact switch in Droppy's own type. The visible control is a tiny
/// custom NSControl rather than AppKit's NSSwitch: creating one system switch
/// per Settings row costs several milliseconds apiece on a cold pane, while
/// this control is just two paths. Unlike a gesture-only SwiftUI drawing it is
/// still a real keyboard and accessibility control.
struct DroppySwitchStyle: ToggleStyle {
    var width: CGFloat = 32
    var height: CGFloat = 18
    var showsLabel = false
    var accessibilityLabel: String?

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            if showsLabel {
                configuration.label
                Spacer(minLength: 8)
            }
            DroppySwitchRepresentable(
                isOn: configuration.$isOn,
                width: width,
                height: height,
                accessibilityLabel: accessibilityLabel
            )
            .frame(width: width, height: height)
        }
    }
}

struct DroppySwitchRepresentable: NSViewRepresentable {
    @Binding var isOn: Bool
    var width: CGFloat = 32
    var height: CGFloat = 18
    var accessibilityLabel: String?

    func makeNSView(context: Context) -> DroppySwitchControl {
        let control = DroppySwitchControl(width: width, height: height)
        control.isOn = isOn
        control.snapKnobToCurrentState()
        control.accessibilityTitle = accessibilityLabel
        control.onChange = { newValue in isOn = newValue }
        return control
    }

    func updateNSView(_ control: DroppySwitchControl, context: Context) {
        control.isOn = isOn
        control.accessibilityTitle = accessibilityLabel
    }
}

/// Two-path switch used inside `DroppySwitchStyle`. It deliberately implements
/// the control contract itself — hit testing, first response, Space/Return,
/// focus ring, AX role/value/press — instead of leaning on NSSwitch's costly
/// AppKit implementation.
final class DroppySwitchControl: NSControl {
    var onChange: ((Bool) -> Void)?
    var accessibilityTitle: String? {
        didSet { setAccessibilityTitle(accessibilityTitle) }
    }

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            setAccessibilityValue(NSNumber(value: isOn ? 1 : 0))
            startKnobAnimation()
        }
    }

    private let controlWidth: CGFloat
    private let controlHeight: CGFloat
    private var pressedInside = false
    private var knobProgress: CGFloat = 0 {
        didSet { needsDisplay = true }
    }
    private var animationTimer: Timer?
    private var animationStart: Date?
    private var animationFrom: CGFloat = 0
    private var animationTo: CGFloat = 0

    init(width: CGFloat, height: CGFloat) {
        controlWidth = width
        controlHeight = height
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        setAccessibilityRole(NSAccessibility.Role(rawValue: "AXSwitch"))
        setAccessibilityValue(NSNumber(value: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override var intrinsicContentSize: NSSize { NSSize(width: controlWidth, height: controlHeight) }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .exterior }
        set { }
    }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5),
                     xRadius: controlHeight / 2 + 1.5, yRadius: controlHeight / 2 + 1.5).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let trackRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = trackRect.height / 2
        let track = NSBezierPath(roundedRect: trackRect, xRadius: radius, yRadius: radius)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let offColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(increasedContrast ? 0.28 : 0.18)
        let onColor = NSColor(hex: DroppyUI.blueHex) ?? .controlAccentColor

        if knobProgress < 1 {
            offColor.withAlphaComponent(offColor.alphaComponent * (1 - knobProgress)).setFill()
            track.fill()
        }
        if knobProgress > 0 {
            onColor.withAlphaComponent(onColor.alphaComponent * knobProgress).setFill()
            track.fill()
        }
        if knobProgress < 0.5 {
            NSColor.white.withAlphaComponent(increasedContrast ? 0.55 : 0.18).setStroke()
            track.lineWidth = increasedContrast ? 1 : 0.5
            track.stroke()
        }

        let inset: CGFloat = 1.5
        let knobDiameter = controlHeight - 3
        let travel = controlWidth - inset * 2 - knobDiameter
        let knobX = inset + travel * knobProgress
        let knobY = (controlHeight - knobDiameter) / 2
        let knobRect = NSRect(x: knobX, y: knobY, width: knobDiameter, height: knobDiameter)
        let knob = NSBezierPath(ovalIn: knobRect)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(pressedInside ? 0.34 : 0.24)
        shadow.shadowBlurRadius = pressedInside ? 2 : 1.5
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill()
        knob.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressedInside = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        pressedInside = NotchPanel.pointerHolds(convert(event.locationInWindow, from: nil), frame: bounds, margin: 2)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = NotchPanel.pointerHolds(convert(event.locationInWindow, from: nil), frame: bounds, margin: 2)
        if pressedInside && inside { toggleFromUser() }
        pressedInside = false
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        // Space is the standard macOS switch key; Return is accepted by the
        // surrounding button-like key loop and is harmless as a second path.
        if event.keyCode == 49 || event.keyCode == 36 { toggleFromUser() }
        else { super.keyDown(with: event) }
    }

    override func accessibilityPerformPress() -> Bool {
        toggleFromUser()
        return true
    }

    /// First presentation must show the persisted state, not replay an
    /// off-to-on animation merely because the control was just created.
    func snapKnobToCurrentState() {
        animationTimer?.invalidate()
        animationTimer = nil
        knobProgress = isOn ? 1 : 0
    }

    private func toggleFromUser() {
        isOn.toggle()
        onChange?(isOn)
    }

    private func startKnobAnimation() {
        animationTimer?.invalidate()
        let target: CGFloat = isOn ? 1 : 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduceMotion, knobProgress != target else {
            knobProgress = target
            return
        }
        animationFrom = knobProgress
        animationTo = target
        animationStart = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self, let start = self.animationStart else { timer.invalidate(); return }
            let duration = 0.16
            let raw = min(1, Date().timeIntervalSince(start) / duration)
            let eased = 1 - pow(1 - raw, 3)
            self.knobProgress = self.animationFrom + (self.animationTo - self.animationFrom) * eased
            if raw >= 1 {
                self.knobProgress = self.animationTo
                timer.invalidate()
                self.animationTimer = nil
            }
        }
        animationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            animationTimer?.invalidate()
            animationTimer = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

/// Checkbox used by Settings rows. The label is drawn inside the control so
/// the whole native hit target, keyboard focus and AX object are the checkbox
/// plus its words, exactly like AppKit's costlier checkbox cell.
struct DroppyCheckboxRepresentable: NSViewRepresentable {
    @Binding var isOn: Bool
    let title: String

    func makeNSView(context: Context) -> DroppyCheckboxControl {
        let control = DroppyCheckboxControl(title: title)
        control.isOn = isOn
        control.onChange = { newValue in isOn = newValue }
        return control
    }

    func updateNSView(_ control: DroppyCheckboxControl, context: Context) {
        control.isOn = isOn
        control.title = title
    }
}

final class DroppyCheckboxControl: NSControl {
    static let boxSize: CGFloat = 14
    private static let labelSpacing: CGFloat = 7

    var onChange: ((Bool) -> Void)?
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
    private var pressedInside = false

    init(title: String) {
        self.title = title
        super.init(frame: NSRect(x: 0, y: 0, width: Self.boxSize, height: 18))
        setAccessibilityRole(.checkBox)
        setAccessibilityTitle(title)
        setAccessibilityValue(NSNumber(value: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override var intrinsicContentSize: NSSize {
        let text = textSize
        return NSSize(width: ceil(Self.boxSize + Self.labelSpacing + text.width + 2),
                      height: max(18, ceil(text.height + 3)))
    }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .exterior }
        set { }
    }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5), xRadius: 5, yRadius: 5).fill()
    }

    private var labelFont: NSFont {
        DroppyFonts.nsFont(.inter,
                           size: DroppyUI.snappedTextSize(DroppyUI.TextSize.emphasis) * DroppyUI.typeScale,
                           weight: .regular)
    }
    private var textSize: NSSize {
        (title as NSString).size(withAttributes: [.font: labelFont])
    }
    private var boxRect: NSRect {
        NSRect(x: 0.5,
               y: (bounds.height - Self.boxSize) / 2,
               width: Self.boxSize - 1,
               height: Self.boxSize - 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = boxRect
        let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let fillAlpha: CGFloat = pressedInside ? 0.16 : (dark ? 0.10 : 0.06)
        (dark ? NSColor.white : NSColor.black).withAlphaComponent(fillAlpha).setFill()
        path.fill()
        (dark ? NSColor.white : NSColor.black).withAlphaComponent(increasedContrast ? 0.55 : 0.16).setStroke()
        path.lineWidth = increasedContrast ? 1 : 0.5
        path.stroke()

        if isOn {
            let check = NSBezierPath()
            check.move(to: NSPoint(x: box.minX + 2.4, y: box.midY - 0.2))
            check.line(to: NSPoint(x: box.minX + 5.2, y: box.minY + 2.7))
            check.line(to: NSPoint(x: box.maxX - 2.0, y: box.maxY - 2.4))
            check.lineWidth = 1.9
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            (NSColor(hex: DroppyUI.blueHex) ?? .controlAccentColor).setStroke()
            check.stroke()
        }

        let text = textSize
        let textOrigin = NSPoint(x: Self.boxSize + Self.labelSpacing,
                                 y: (bounds.height - text.height) / 2)
        (title as NSString).draw(at: textOrigin, withAttributes: [
            .font: labelFont,
            .foregroundColor: NSColor.white,
        ])
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressedInside = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        pressedInside = bounds.contains(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if pressedInside && inside { toggleFromUser() }
        pressedInside = false
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 { toggleFromUser() }
        else { super.keyDown(with: event) }
    }

    override func accessibilityPerformPress() -> Bool {
        toggleFromUser()
        return true
    }

    private func toggleFromUser() {
        isOn.toggle()
        onChange?(isOn)
    }
}

struct TagPill: View {
    let text: String
    var tint: Color = DroppyUI.accent
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 8, weight: .bold))
            }
            Text(text).font(DroppyUI.font(9.5, .semibold))
        }
        // A pill is one line: in a crowded header "9 overdue" used to wrap onto
        // two lines and stretch the capsule instead of the subtitle giving way.
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Rows in the island are mouse-first, so they brighten under the pointer.
/// `base` keeps the resting surface; `hover` is the pointer-over surface.
struct HoverRowStyle: ViewModifier {
    var base: Double = 0.035
    var hover: Double = 0.085
    var radius: CGFloat = 7
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                .white.opacity(hovering ? hover : base),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { entering in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { hovering = entering }
            }
    }
}

/// A hover wash for buttons that draw their own surface: a faint white layer
/// fades in over the label. `radius: 99` renders as a circle or capsule.
struct HoverSheen: ViewModifier {
    var radius: CGFloat
    var amount: Double = 0.055
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.white.opacity(hovering ? amount : 0))
                    .allowsHitTesting(false)
            }
            .onHover { entering in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { hovering = entering }
            }
    }
}

/// The island's `.plain` replacement: same resting look, plus a soft press
/// response so every tappable thing gives a little under the click.
struct DroppyPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: configuration.isPressed)
    }
}

