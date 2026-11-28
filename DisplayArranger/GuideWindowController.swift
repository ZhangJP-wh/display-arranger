import AppKit

final class GuideWindowController: NSObject {
    static let shared = GuideWindowController()

    private var window: NSWindow?
    private var detail: NSTextField?
    private var permissionMode = false

    func showPermission() {
        permissionMode = true
        build(
            title: Copy.guidePermissionTitle,
            body: Copy.permissionBody,
            permission: true
        )
        present()
    }

    func showWelcome() {
        permissionMode = false
        build(
            title: Copy.guideWelcomeTitle,
            body: Copy.welcomeBody,
            permission: false
        )
        present()
    }

    func close() {
        window?.orderOut(nil)
    }

    func noteTrusted() {
        guard permissionMode, let detail else { return }
        detail.isHidden = false
        detail.textColor = .secondaryLabelColor
        detail.stringValue = Copy.permissionGranted
    }

    private func present() {
        NSApp.activate()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build(title: String, body: String, permission: Bool) {
        window?.orderOut(nil)

        let panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = Copy.appName
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.contentMinSize = NSSize(width: 420, height: 360)

        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        heading.textColor = .labelColor

        let message = NSTextField(wrappingLabelWithString: body)
        message.font = .systemFont(ofSize: 13)
        message.textColor = .labelColor
        message.preferredMaxLayoutWidth = 440

        let note = NSTextField(wrappingLabelWithString: "")
        note.font = .systemFont(ofSize: 13)
        note.textColor = .systemRed
        note.preferredMaxLayoutWidth = 440
        note.isHidden = true
        detail = note

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        if permission {
            let open = NSButton(title: Copy.openAccessibilitySettings, target: self, action: #selector(openSettings))
            open.bezelStyle = .rounded
            let confirm = NSButton(title: Copy.iAllowedIt, target: self, action: #selector(confirmAllowed))
            confirm.bezelStyle = .rounded
            confirm.keyEquivalent = "\r"
            let later = NSButton(title: Copy.later, target: self, action: #selector(dismiss))
            later.bezelStyle = .rounded
            buttons.addArrangedSubview(open)
            buttons.addArrangedSubview(confirm)
            buttons.addArrangedSubview(later)
        } else {
            let ok = NSButton(title: Copy.gotIt, target: self, action: #selector(dismiss))
            ok.bezelStyle = .rounded
            ok.keyEquivalent = "\r"
            buttons.addArrangedSubview(ok)
        }

        let stack = NSStackView(views: [icon, heading, message, note, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(stack)
        if let content = panel.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20)
            ])
        }
        panel.setContentSize(NSSize(width: 500, height: 720))
        panel.contentView?.layoutSubtreeIfNeeded()
        let measured = stack.fittingSize.height + 48
        let minimum: CGFloat = permission ? 620 : 460
        panel.setContentSize(NSSize(width: 500, height: min(780, max(minimum, measured))))
        window = panel
    }

    @objc private func openSettings() {
        AccessibilityPermission.prompt()
        SystemSettingsLinks.openAccessibility()
    }

    @objc private func confirmAllowed() {
        if AccessibilityPermission.isTrusted {
            noteTrusted()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.close()
            }
        } else if let detail {
            detail.isHidden = false
            detail.textColor = .systemRed
            detail.stringValue = Copy.permissionStillMissing
        }
    }

    @objc private func dismiss() {
        close()
    }
}
