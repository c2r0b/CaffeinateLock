import AppKit
import Carbon.HIToolbox

/// Click-to-focus field that records the next key press (with modifiers) as an `UnlockCombo`.
final class KeyRecorderView: NSView {
    private(set) var combo: UnlockCombo {
        didSet { refresh() }
    }

    private let label = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")

    init(combo: UnlockCombo) {
        self.combo = combo
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1

        label.font = .monospacedSystemFont(ofSize: 22, weight: .semibold)
        label.alignment = .center
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center

        let stack = NSStackView(views: [label, hint])
        stack.orientation = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        defer { refresh() }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { refresh() }
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if !record(event) { super.keyDown(with: event) }
    }

    // Command/Control combos arrive here instead of keyDown, so they must be captured here too.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        return record(event)
    }

    /// Returns false for keys that should keep their dialog meaning (plain Return, Escape, Tab).
    private func record(_ event: NSEvent) -> Bool {
        let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)).intersection(UnlockCombo.relevantFlags)
        if flags.isEmpty, [kVK_Return, kVK_Escape, kVK_Tab, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
            return false
        }
        if let key = KeyLayout.baseCharacter(for: event.keyCode), let combo = UnlockCombo(modifiers: flags, key: key) {
            self.combo = combo
        } else {
            NSSound.beep()
        }
        return true
    }

    private func refresh() {
        let focused = window?.firstResponder === self
        label.stringValue = combo.displayString
        hint.stringValue = focused ? "Press a new key combination" : "Click here, then press a key combination"
        layer?.borderColor = (focused ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
    }
}
