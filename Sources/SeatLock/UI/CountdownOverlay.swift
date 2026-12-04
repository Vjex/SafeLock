import AppKit

final class CountdownOverlay {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var deadline: TimeInterval = 0
    private var refreshTimer: Timer?

    func show(seconds: TimeInterval) {
        deadline = Clock.now() + seconds
        if panel == nil {
            buildPanel()
        }
        updateText()
        position()
        panel?.orderFrontRegardless()
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateText() }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    func hide() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        panel?.orderOut(nil)
    }

    private func buildPanel() {
        let size = NSSize(width: 360, height: 96)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false

        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        container.material = .hudWindow
        container.blendingMode = .behindWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 16
        container.layer?.masksToBounds = true

        let text = NSTextField(labelWithString: "")
        text.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        text.alignment = .center
        text.textColor = .white
        text.frame = NSRect(x: 16, y: 44, width: size.width - 32, height: 30)

        let hint = NSTextField(labelWithString: "Move the mouse or press a key to stay unlocked")
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.alignment = .center
        hint.textColor = NSColor.white.withAlphaComponent(0.8)
        hint.frame = NSRect(x: 16, y: 18, width: size.width - 32, height: 18)

        container.addSubview(text)
        container.addSubview(hint)
        panel.contentView = container
        self.panel = panel
        label = text
    }

    private func position() {
        guard let panel, let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let origin = NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 40)
        panel.setFrameOrigin(origin)
    }

    private func updateText() {
        let remaining = max(0, deadline - Clock.now())
        label?.stringValue = "Locking in \(Int(remaining.rounded(.up))) s"
    }
}
