import AppKit

final class LockOverlay {
    enum TouchIDState: Equatable {
        case hidden
        case idle(message: String?)
        case waiting
        case unavailable(reason: String)
    }

    private struct Screen {
        let panel: NSPanel
        let button: NSButton
        let status: NSTextField
    }

    private var screens: [Screen] = []

    func show(touchID: TouchIDState) {
        hide()
        screens = NSScreen.screens.map(makePanel)
        screens.forEach { $0.panel.orderFrontRegardless() }
        update(touchID: touchID)
    }

    func hide() {
        screens.forEach { $0.panel.orderOut(nil) }
        screens.removeAll()
    }

    func update(touchID state: TouchIDState) {
        for screen in screens {
            screen.button.isHidden = true
            screen.status.isHidden = false
            switch state {
            case .hidden:
                screen.status.isHidden = true
            case .idle(let message):
                screen.button.isHidden = false
                screen.button.isEnabled = true
                screen.status.stringValue = [message, "Click the button or press Return to unlock with Touch ID."]
                    .compactMap { $0 }.joined(separator: "\n")
            case .waiting:
                screen.button.isHidden = false
                screen.button.isEnabled = false
                screen.status.stringValue = "Touch the Touch ID sensor… (Esc to cancel)"
            case .unavailable(let reason):
                screen.status.stringValue = "Touch ID unlock unavailable: \(reason)\nUse your unlock key instead."
            }
            // The system Touch ID prompt is a normal modal panel; keep it visible above the overlay while waiting.
            // Input stays blocked by the event tap regardless of the overlay's level.
            screen.panel.level = state == .waiting ? .floating : .screenSaver
            screen.panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Whether a point in CGEvent global coordinates (origin top-left of the main display) hits a visible Touch ID button.
    func touchIDButtonContains(_ point: CGPoint) -> Bool {
        guard let mainHeight = NSScreen.screens.first?.frame.maxY else { return false }
        return screens.contains { screen in
            guard !screen.button.isHidden, screen.button.isEnabled else { return false }
            let rect = screen.panel.convertToScreen(screen.button.convert(screen.button.bounds, to: nil))
            let flipped = CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
            return flipped.contains(point)
        }
    }

    private func makePanel(for screen: NSScreen) -> Screen {
        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setFrame(screen.frame, display: false)

        let label = NSTextField(labelWithString: "LOCKED")
        label.font = .systemFont(ofSize: 64, weight: .bold)
        label.textColor = .white
        label.alignment = .center

        // Clicks never reach this button: the event tap swallows them and checks the button's frame itself.
        let button = NSButton(title: "Unlock with Touch ID", target: nil, action: nil)
        button.image = NSImage(systemSymbolName: "touchid", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.font = .systemFont(ofSize: 18, weight: .medium)

        let status = NSTextField(wrappingLabelWithString: "")
        status.font = .systemFont(ofSize: 15)
        status.textColor = NSColor.white.withAlphaComponent(0.85)
        status.alignment = .center
        status.preferredMaxLayoutWidth = 560

        let stack = NSStackView(views: [label, button, status])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 20
        stack.setCustomSpacing(32, after: label)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: screen.frame.size))
        content.material = .hudWindow
        content.blendingMode = .behindWindow
        // The panel never becomes key, so the default .followsWindowActiveState would render it unblurred.
        content.state = .active
        content.appearance = NSAppearance(named: .darkAqua)
        content.autoresizingMask = [.width, .height]

        let tint = NSView(frame: content.bounds)
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        tint.autoresizingMask = [.width, .height]
        content.addSubview(tint)

        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 40),
        ])
        panel.contentView = content
        content.layoutSubtreeIfNeeded()
        return Screen(panel: panel, button: button, status: status)
    }
}
