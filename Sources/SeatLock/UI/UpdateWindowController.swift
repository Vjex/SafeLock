import AppKit

final class UpdateWindowController: NSObject, NSWindowDelegate {
    private let settings: Settings
    private let eventLog: EventLog
    private let checker: UpdateChecker
    private let installer = UpdateInstaller()

    private var window: NSWindow?
    private var decision: UpdateDecision = .upToDate
    private var startupFlowFinished = false
    private var pendingOptionalDecision: UpdateDecision?
    private var lastAutomaticCheck: Date?
    private var isChecking = false
    private var isInstalling = false

    private let iconLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let notesLabel = NSTextField(wrappingLabelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let buttonRow = NSStackView()

    private static let contentWidth: CGFloat = 440
    private static let automaticCheckInterval: TimeInterval = 600

    init(settings: Settings, eventLog: EventLog) {
        self.settings = settings
        self.eventLog = eventLog
        let overrideURL = UserDefaults.standard.string(forKey: "updateManifestURL").flatMap(URL.init(string:))
        checker = UpdateChecker(manifestURL: overrideURL ?? UpdateChecker.defaultManifestURL)
        super.init()
    }

    func checkAutomatically() {
        if let lastAutomaticCheck, Date().timeIntervalSince(lastAutomaticCheck) < Self.automaticCheckInterval { return }
        guard !isChecking, !isInstalling, window?.isVisible != true else { return }
        lastAutomaticCheck = Date()
        isChecking = true
        checker.fetch { [weak self] result in
            guard let self else { return }
            self.isChecking = false
            switch result {
            case let .success(manifest):
                let decision = UpdateDecision.decide(
                    currentVersion: UpdateChecker.currentVersion, manifest: manifest,
                    skippedVersion: self.settings.skippedUpdateVersion)
                self.eventLog.record("Update check: latest \(manifest.latestVersion), minimum \(manifest.minimumVersion), this \(UpdateChecker.currentVersion)")
                switch decision {
                case .mandatory:
                    self.present(decision)
                case .optional where self.startupFlowFinished:
                    self.present(decision)
                case .optional:
                    self.pendingOptionalDecision = decision
                case .upToDate:
                    break
                }
            case let .failure(error):
                self.eventLog.record("Update check failed: \(error.localizedDescription)")
            }
        }
    }

    func markStartupFlowFinished() {
        startupFlowFinished = true
        if let pendingOptionalDecision {
            self.pendingOptionalDecision = nil
            present(pendingOptionalDecision)
        }
    }

    func checkManually() {
        guard !isChecking, !isInstalling else { return }
        isChecking = true
        checker.fetch { [weak self] result in
            guard let self else { return }
            self.isChecking = false
            switch result {
            case let .success(manifest):
                let decision = UpdateDecision.decide(currentVersion: UpdateChecker.currentVersion, manifest: manifest, skippedVersion: nil)
                if case .upToDate = decision {
                    self.showAlert(title: "You're up to date ✅", text: "Safe Lock \(UpdateChecker.currentVersion) is the latest version.")
                } else {
                    self.present(decision)
                }
            case let .failure(error):
                self.showAlert(title: "Could not check for updates", text: error.localizedDescription)
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard case .mandatory = decision else { return !isInstalling }
        return false
    }

    private func present(_ decision: UpdateDecision) {
        let manifest: UpdateManifest
        let isMandatory: Bool
        switch decision {
        case .upToDate: return
        case let .optional(optionalManifest): manifest = optionalManifest; isMandatory = false
        case let .mandatory(mandatoryManifest): manifest = mandatoryManifest; isMandatory = true
        }
        self.decision = decision
        if window == nil {
            buildWindow()
        }
        window?.styleMask = isMandatory ? [.titled] : [.titled, .closable]
        iconLabel.stringValue = isMandatory ? "⚠️" : "🚀"
        titleLabel.stringValue = isMandatory ? "Update required: Safe Lock \(manifest.latestVersion)" : "Safe Lock \(manifest.latestVersion) is available"
        subtitleLabel.stringValue = isMandatory
            ? "Ye update zaroori hai. Aapke paas \(UpdateChecker.currentVersion) hai, ise chalane ke liye update karna padega."
            : "Naya version aa gaya! 🎉 Aapke paas \(UpdateChecker.currentVersion) hai."
        notesLabel.stringValue = manifest.releaseNotes ?? ""
        notesLabel.isHidden = (manifest.releaseNotes ?? "").isEmpty
        progressBar.isHidden = true
        statusLabel.isHidden = true
        setButtons(isMandatory ? [
            ("Quit Safe Lock", #selector(quitApplication), false),
            ("Update Now", #selector(updateNow), true),
        ] : [
            ("Skip This Version", #selector(skipVersion), false),
            ("Later", #selector(later), false),
            ("Update Now", #selector(updateNow), true),
        ])
        fitAndShow()
    }

    private func buildWindow() {
        let updateWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 200),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        updateWindow.title = "Safe Lock Update"
        updateWindow.isReleasedWhenClosed = false
        updateWindow.level = .floating
        updateWindow.delegate = self

        iconLabel.font = .systemFont(ofSize: 40)
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.maximumNumberOfLines = 3
        subtitleLabel.preferredMaxLayoutWidth = Self.contentWidth - 48
        for label in [notesLabel, statusLabel] {
            label.font = .systemFont(ofSize: 12)
            label.isSelectable = false
            label.preferredMaxLayoutWidth = Self.contentWidth - 48
        }
        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.widthAnchor.constraint(equalToConstant: Self.contentWidth - 48).isActive = true
        buttonRow.spacing = 8

        let stack = NSStackView(views: [iconLabel, titleLabel, subtitleLabel, notesLabel, progressBar, statusLabel, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(16, after: statusLabel)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: Self.contentWidth),
        ])
        updateWindow.contentView = content
        window = updateWindow
    }

    private func setButtons(_ buttons: [(title: String, action: Selector, isDefault: Bool)]) {
        buttonRow.arrangedSubviews.forEach { view in view.removeFromSuperview() }
        for button in buttons {
            let control = NSButton(title: button.title, target: self, action: button.action)
            control.bezelStyle = .rounded
            control.controlSize = .large
            if button.isDefault {
                control.keyEquivalent = "\r"
            }
            buttonRow.addArrangedSubview(control)
        }
    }

    private func fitAndShow() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
        if !window.isVisible {
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private var currentManifest: UpdateManifest? {
        switch decision {
        case let .optional(manifest), let .mandatory(manifest): return manifest
        case .upToDate: return nil
        }
    }

    @objc private func updateNow() {
        guard let manifest = currentManifest else { return }
        isInstalling = true
        window?.styleMask = [.titled]
        setButtons([])
        progressBar.isHidden = false
        progressBar.doubleValue = 0
        statusLabel.isHidden = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "Downloading Safe Lock \(manifest.latestVersion)…"
        fitAndShow()
        eventLog.record("Update: downloading \(manifest.latestVersion)")
        let currentAppURL = Bundle.main.bundleURL
        installer.onProgress = { [weak self] fraction in self?.progressBar.doubleValue = fraction }
        installer.prepareUpdate(manifest: manifest, currentAppURL: currentAppURL) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(stagedAppURL):
                self.progressBar.doubleValue = 1
                self.statusLabel.stringValue = "Installing… Safe Lock will restart in a moment."
                do {
                    let targetURL = try UpdateInstaller.launchSwap(
                        stagedAppURL: stagedAppURL, currentAppURL: currentAppURL, relaunch: true,
                        waitForProcess: ProcessInfo.processInfo.processIdentifier)
                    self.eventLog.record("Update: installing \(manifest.latestVersion) to \(targetURL.path), restarting")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
                } catch {
                    self.showFailure(error)
                }
            case let .failure(error):
                self.showFailure(error)
            }
        }
    }

    private func showFailure(_ error: Error) {
        isInstalling = false
        eventLog.record("Update failed: \(error.localizedDescription)")
        progressBar.isHidden = true
        statusLabel.isHidden = false
        statusLabel.textColor = .systemRed
        statusLabel.stringValue = "Update failed: \(error.localizedDescription)"
        let isMandatory: Bool
        if case .mandatory = decision { isMandatory = true } else { isMandatory = false }
        window?.styleMask = isMandatory ? [.titled] : [.titled, .closable]
        setButtons([
            (isMandatory ? "Quit Safe Lock" : "Close", isMandatory ? #selector(quitApplication) : #selector(later), false),
            ("Download Manually", #selector(downloadManually), false),
            ("Try Again", #selector(updateNow), true),
        ])
        fitAndShow()
    }

    @objc private func skipVersion() {
        if let manifest = currentManifest {
            settings.skippedUpdateVersion = manifest.latestVersion
            eventLog.record("Update: skipped \(manifest.latestVersion)")
        }
        window?.close()
    }

    @objc private func later() {
        window?.close()
    }

    @objc private func downloadManually() {
        NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
    }

    @objc private func quitApplication() {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
