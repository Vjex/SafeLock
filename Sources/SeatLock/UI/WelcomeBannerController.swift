import AppKit

final class WelcomeBannerController: NSObject, NSWindowDelegate {
    private let settings: Settings
    private let isFaceRegistered: () -> Bool
    private let openSettings: () -> Void
    private let useSlackGuard: () -> Void
    private var window: NSWindow?
    private var contentContainer: NSView?
    private var highlightsStack: NSStackView?
    private var disclaimerStack: NSStackView?
    private var dontShowAgainCheckbox: NSButton?
    private var onDismiss: (() -> Void)?

    private static let bannerWidth: CGFloat = 560
    private static let innerWidth: CGFloat = bannerWidth - 64

    init(settings: Settings, isFaceRegistered: @escaping () -> Bool,
         openSettings: @escaping () -> Void, useSlackGuard: @escaping () -> Void) {
        self.settings = settings
        self.isFaceRegistered = isFaceRegistered
        self.openSettings = openSettings
        self.useSlackGuard = useSlackGuard
        super.init()
    }

    func showIfEnabled(then completion: @escaping () -> Void) {
        guard settings.showWelcomeBanner else {
            completion()
            return
        }
        show(then: completion)
    }

    func show(then completion: (() -> Void)? = nil) {
        if let pendingCompletion = onDismiss, window?.isVisible == true {
            onDismiss = {
                pendingCompletion()
                completion?()
            }
        } else {
            onDismiss = completion
        }
        if window == nil {
            buildWindow()
        }
        reloadHighlights()
        dontShowAgainCheckbox?.state = settings.showWelcomeBanner ? .off : .on
        fitWindowToContent()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settings.showWelcomeBanner = dontShowAgainCheckbox?.state != .on
        let completion = onDismiss
        onDismiss = nil
        completion?()
    }

    @objc private func closeBanner() {
        window?.close()
    }

    private func fitWindowToContent() {
        guard let contentContainer, let window else { return }
        contentContainer.layoutSubtreeIfNeeded()
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(contentContainer.fittingSize)
        window.setFrameTopLeftPoint(topLeft)
    }

    @objc private func switchToSlackGuard() {
        useSlackGuard()
        reloadHighlights()
        fitWindowToContent()
    }

    @objc private func closeAndOpenSettings() {
        window?.close()
        openSettings()
    }

    private func reloadHighlights() {
        guard let highlightsStack, let disclaimerStack else { return }
        highlightsStack.arrangedSubviews.forEach { view in view.removeFromSuperview() }
        let schedule = settings.schedule
        let isSlackGuard = settings.profileKind == .slackGuard
        if isSlackGuard {
            let watchText = settings.slackGuardWatchWhileOpen
                ? " It also keeps an eye out while Slack stays open 👀"
                : ""
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "🛡️", title: "Slack Guard is ON (default mode)",
                text: "Every time Slack opens, Safe Lock checks it's really you. Someone else? Instant lock." + watchText))
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "🚶", title: "Want it to lock when you walk away?",
                text: "Settings → Modes → Auto Lock (smart). \(ProfileKind.allCases.count) modes, so your battery stays happy."))
        } else {
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "🛡️", title: "Default mode: Slack Guard",
                text: "Checks it's you whenever Slack opens; anyone else gets locked out. Right now you're using \(settings.profileKind.title)."))
            let switchButton = NSButton(title: "🛡️ Switch to Slack Guard", target: self, action: #selector(switchToSlackGuard))
            switchButton.bezelStyle = .rounded
            highlightsStack.addArrangedSubview(Self.indentedForHighlight(switchButton))
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "🚶", title: "Auto Lock is ON: walk away, Mac locks",
                text: "Mode: \(settings.profileKind.title). Change it any time in Settings → Modes."))
        }
        if schedule.isAlwaysActive {
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "⏰", title: "On duty 24×7",
                text: "Only need it during office hours? Settings → Schedule."))
        } else {
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "⏰", title: "Office hours only: \(schedule.summary)",
                text: "After hours the camera rests and your battery smiles. Change the hours or pick \"Always\" in Settings → Schedule."))
        }
        if isSlackGuard, !isFaceRegistered() {
            let step = settings.hasCompletedFirstRun
                ? "Settings → Slack Guard → Register / Update My Face."
                : "Click OK, then press Start in Step 1 of the next window."
            highlightsStack.addArrangedSubview(Self.highlightRow(
                emoji: "👤", title: "First, let Safe Lock meet your face", text: step))
        }
        disclaimerStack.isHidden = !(isSlackGuard && !settings.slackGuardWatchWhileOpen)
    }

    private static func indentedForHighlight(_ view: NSView) -> NSView {
        let wrapper = NSStackView(views: [view])
        wrapper.edgeInsets = NSEdgeInsets(top: 0, left: 42, bottom: 4, right: 0)
        return wrapper
    }

    private static func makeDisclaimer() -> NSStackView {
        let titleLabel = NSTextField(labelWithString: "⚠️ IMPORTANT: please read this")
        titleLabel.font = .systemFont(ofSize: 14, weight: .heavy)
        titleLabel.textColor = .systemRed
        let bodyLabel = NSTextField(wrappingLabelWithString: "Slack Guard checks only when Slack comes to the FRONT (or when someone types in Slack after 30 s away). If you leave Slack open and someone quietly reads it, your Mac will NOT lock.")
        bodyLabel.font = .systemFont(ofSize: 12, weight: .medium)
        bodyLabel.isSelectable = false
        bodyLabel.preferredMaxLayoutWidth = innerWidth - 28
        let fixLabel = NSTextField(wrappingLabelWithString: "Fix: turn on Settings → Slack Guard → \"Keep checking while Slack is open\", or use an Auto Lock mode.")
        fixLabel.font = .systemFont(ofSize: 12, weight: .bold)
        fixLabel.isSelectable = false
        fixLabel.preferredMaxLayoutWidth = innerWidth - 28
        let disclaimer = NSStackView(views: [titleLabel, bodyLabel, fixLabel])
        disclaimer.orientation = .vertical
        disclaimer.alignment = .leading
        disclaimer.spacing = 6
        disclaimer.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        disclaimer.wantsLayer = true
        disclaimer.layer?.cornerRadius = 12
        disclaimer.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.14).cgColor
        disclaimer.layer?.borderWidth = 2
        disclaimer.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.8).cgColor
        disclaimer.translatesAutoresizingMaskIntoConstraints = false
        disclaimer.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        return disclaimer
    }

    private static func highlightRow(emoji: String, title: String, text: String) -> NSView {
        let emojiLabel = NSTextField(labelWithString: emoji)
        emojiLabel.font = .systemFont(ofSize: 22)
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
        let textLabel = NSTextField(wrappingLabelWithString: text)
        textLabel.font = .systemFont(ofSize: 12)
        textLabel.textColor = NSColor.labelColor.withAlphaComponent(0.78)
        textLabel.isSelectable = false
        let textWidth = innerWidth - 28 - 44
        textLabel.preferredMaxLayoutWidth = textWidth
        let textColumn = NSStackView(views: [titleLabel, textLabel])
        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = 2
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        textColumn.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
        let row = NSStackView(views: [emojiLabel, textColumn])
        row.alignment = .top
        row.spacing = 10
        return row
    }

    private func buildWindow() {
        let bannerWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.bannerWidth, height: 400),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false)
        bannerWindow.titlebarAppearsTransparent = true
        bannerWindow.titleVisibility = .hidden
        bannerWindow.isMovableByWindowBackground = true
        bannerWindow.isReleasedWhenClosed = false
        bannerWindow.level = .floating
        bannerWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        bannerWindow.delegate = self

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active

        let heroView = Self.makeHeroView()
        let titleLabel = label("Your Mac just got a bodyguard 😎", font: .systemFont(ofSize: 22, weight: .heavy))
        let bodyLabel = label(
            "Nobody can post \"Drinks are on me! 🎉\" from your Slack anymore.",
            font: .systemFont(ofSize: 15, weight: .medium))
        bodyLabel.textColor = .secondaryLabelColor

        let tagline = label(
            "The camera only checks if it's you. No photos, no videos, no gossip. 🤐",
            font: .systemFont(ofSize: 14, weight: .semibold))
        tagline.textColor = .controlAccentColor
        tagline.translatesAutoresizingMaskIntoConstraints = false
        let taglineBox = NSView()
        taglineBox.wantsLayer = true
        taglineBox.layer?.cornerRadius = 12
        taglineBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        taglineBox.addSubview(tagline)
        NSLayoutConstraint.activate([
            tagline.leadingAnchor.constraint(equalTo: taglineBox.leadingAnchor, constant: 14),
            tagline.trailingAnchor.constraint(equalTo: taglineBox.trailingAnchor, constant: -14),
            tagline.topAnchor.constraint(equalTo: taglineBox.topAnchor, constant: 10),
            tagline.bottomAnchor.constraint(equalTo: taglineBox.bottomAnchor, constant: -10),
        ])

        let highlights = NSStackView()
        highlights.orientation = .vertical
        highlights.alignment = .leading
        highlights.spacing = 10
        highlights.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        highlights.wantsLayer = true
        highlights.layer?.cornerRadius = 12
        highlights.layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.16).cgColor
        highlights.layer?.borderWidth = 1.5
        highlights.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.6).cgColor
        highlights.translatesAutoresizingMaskIntoConstraints = false

        let disclaimer = Self.makeDisclaimer()
        let checkbox = NSButton(checkboxWithTitle: "Don't show this again (undo in Settings → General)", target: nil, action: nil)

        let settingsButton = NSButton(title: "⚙️ Settings", target: self, action: #selector(closeAndOpenSettings))
        settingsButton.bezelStyle = .rounded
        settingsButton.controlSize = .large
        let closeButton = NSButton(title: "OK", target: self, action: #selector(closeBanner))
        closeButton.bezelStyle = .rounded
        closeButton.controlSize = .large
        closeButton.keyEquivalent = "\r"
        let buttonRow = NSStackView(views: [settingsButton, closeButton])
        buttonRow.spacing = 12

        let stack = NSStackView(views: [heroView, titleLabel, bodyLabel, taglineBox, highlights, disclaimer, checkbox, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.setCustomSpacing(16, after: heroView)
        stack.spacing = 12
        stack.setCustomSpacing(16, after: disclaimer)
        stack.edgeInsets = NSEdgeInsets(top: 34, left: 32, bottom: 20, right: 32)
        stack.translatesAutoresizingMaskIntoConstraints = false

        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            background.widthAnchor.constraint(equalToConstant: Self.bannerWidth),
            taglineBox.widthAnchor.constraint(equalToConstant: Self.innerWidth),
            highlights.widthAnchor.constraint(equalToConstant: Self.innerWidth),
        ])

        bannerWindow.contentView = background
        contentContainer = background
        window = bannerWindow
        highlightsStack = highlights
        disclaimerStack = disclaimer
        dontShowAgainCheckbox = checkbox
    }

    private static func makeHeroView() -> NSView {
        guard let gifURL = Bundle.main.url(forResource: "welcome", withExtension: "gif"),
              let gifImage = NSImage(contentsOf: gifURL) else {
            let fallbackLabel = NSTextField(labelWithString: "🕵️🔒")
            fallbackLabel.font = .systemFont(ofSize: 56)
            return fallbackLabel
        }
        let gifView = NSImageView(image: gifImage)
        gifView.animates = true
        gifView.imageScaling = .scaleProportionallyUpOrDown
        gifView.wantsLayer = true
        gifView.layer?.cornerRadius = 14
        gifView.layer?.masksToBounds = true
        gifView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            gifView.widthAnchor.constraint(equalToConstant: 380),
            gifView.heightAnchor.constraint(equalTo: gifView.widthAnchor, multiplier: 170.0 / 440.0),
        ])
        return gifView
    }

    private func label(_ text: String, font: NSFont) -> NSTextField {
        let textField = NSTextField(wrappingLabelWithString: text)
        textField.font = font
        textField.alignment = .center
        textField.preferredMaxLayoutWidth = Self.innerWidth - 28
        textField.isSelectable = false
        return textField
    }
}
