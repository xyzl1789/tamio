#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
import Combine
import GhosttyTerminal
import SwiftUI
import TamioDesign

/// Whether a program in the terminal may put text on the clipboard with
/// OSC 52, as tmux and Neovim do over SSH. Off unless the user turns it on:
/// whatever a server prints could otherwise replace what was copied here. A
/// program never gets to read the clipboard, whatever this says.
public enum RemoteClipboardPreference {
    public static let allowsWriteKey = "sb.moe.tamio.terminal.allowsRemoteClipboardWrite"

    static var allowsWrite: Bool { UserDefaults.standard.bool(forKey: allowsWriteKey) }
}

/// A copy a program asked for while that is off. OSC 52 has no reply, so
/// the program believes it copied; the notice says it did not, and lets the
/// user allow the latest one. The request waits, unanswered, while the
/// notice shows, and is denied when it goes.
final class RemoteClipboardNotice: ObservableObject, @unchecked Sendable {
    @MainActor @Published private(set) var shown = false
    @MainActor private var pending: TerminalClipboardConfirmationRequest?
    @MainActor private var dismissal: Task<Void, Never>?
    /// After the user closes the notice, further copies are denied without
    /// it for a while, so a program copying in a loop cannot keep it up.
    @MainActor private var quietUntil: ContinuousClock.Instant?

    static let visibleFor: Duration = .seconds(8)
    static let quietFor: Duration = .seconds(30)

    @MainActor func hold(_ request: TerminalClipboardConfirmationRequest) {
        if let quietUntil, ContinuousClock.now < quietUntil {
            request.respond(allow: false)
            return
        }
        // One notice for a burst of copies: only the latest can be allowed.
        pending?.respond(allow: false)
        pending = request
        if !shown { shown = true }
        dismissal?.cancel()
        dismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.visibleFor)
            guard !Task.isCancelled else { return }
            self?.finish(allow: false)
        }
    }

    @MainActor func allowOnce() { finish(allow: true) }

    @MainActor func close() {
        quietUntil = ContinuousClock.now + Self.quietFor
        finish(allow: false)
    }

    /// Denies what is waiting, for a terminal being torn down.
    @MainActor func cancel() {
        dismissal?.cancel()
        pending?.respond(allow: false)
        pending = nil
    }

    @MainActor private func finish(allow: Bool) {
        dismissal?.cancel()
        dismissal = nil
        pending?.respond(allow: allow)
        pending = nil
        shown = false
    }
}

/// Floats over the top of the terminal rather than pushing it down, so the
/// terminal keeps its size and the program's screen does not reflow.
struct RemoteClipboardNoticeBar: View {
    @ObservedObject var notice: RemoteClipboardNotice

    var body: some View {
        #if os(macOS)
            RemoteClipboardNoticeBarMacBridge(notice: notice)
        #else
            RemoteClipboardNoticeBarIOSBridge(notice: notice)
        #endif
    }
}

/// The switch in Settings › Mouse & Clipboard, supplied by this package so
/// every app that shows the terminal's settings has it.
struct RemoteClipboardSettings: View {
    var body: some View {
        #if os(macOS)
            RemoteClipboardSettingsMacBridge()
        #else
            RemoteClipboardSettingsIOSBridge()
        #endif
    }

    static var section: ConfigHostSettingsSection {
        ConfigHostSettingsSection(
            id: "input.programs",
            keywords: "osc 52 osc52 clipboard copy program remote server tmux neovim vim allow block"
        ) { RemoteClipboardSettings() }
    }
}

#if os(macOS)
    private struct RemoteClipboardNoticeBarMacBridge: NSViewRepresentable {
        let notice: RemoteClipboardNotice

        func makeNSView(context _: Context) -> RemoteClipboardNoticeBarNSView {
            RemoteClipboardNoticeBarNSView(notice: notice)
        }

        func updateNSView(_: RemoteClipboardNoticeBarNSView, context _: Context) {}
    }

    @MainActor
    final class RemoteClipboardNoticeBarNSView: NSView {
        private let notice: RemoteClipboardNotice
        private let card = RXNativeCardView()
        private var cancellable: AnyCancellable?
        private var topConstraint: NSLayoutConstraint?

        init(notice: RemoteClipboardNotice) {
            self.notice = notice
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            wantsLayer = true

            card.cornerRadius = RX.Radius.lg
            card.translatesAutoresizingMaskIntoConstraints = false
            card.toolTip = ConfigLayout.tr(
                "terminal.clipboard.help",
                default: "A program asked to copy text with OSC 52. Settings › Mouse & Clipboard can allow it every time."
            )

            let icon = NSImageView()
            let img = RXIcon.appKitImage("doc.on.clipboard") ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
            img?.isTemplate = true
            icon.image = img
            icon.contentTintColor = RXNativeColor.inkSecondary
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16),
            ])

            let label = NSTextField(wrappingLabelWithString: ConfigLayout.tr("terminal.clipboard.blocked", default: "Blocked a program from copying to the clipboard"))
            label.font = RXNativeFont.body
            label.textColor = RXNativeColor.ink
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let allowButton = RXNativeButton(title: ConfigLayout.tr("terminal.clipboard.allow_once", default: "Allow Once"), style: .tonal, size: .small, target: self, action: #selector(allowTapped))

            let closeButton = NSButton()
            let xImg = RXIcon.appKitImage("xmark") ?? NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            xImg?.isTemplate = true
            closeButton.image = xImg
            closeButton.isBordered = false
            closeButton.bezelStyle = .inline
            closeButton.contentTintColor = RXNativeColor.inkSecondary
            closeButton.toolTip = ConfigLayout.tr("terminal.clipboard.close", default: "Close")
            closeButton.setAccessibilityLabel(ConfigLayout.tr("terminal.clipboard.close", default: "Close"))
            closeButton.target = self
            closeButton.action = #selector(closeTapped)
            closeButton.setContentHuggingPriority(.required, for: .horizontal)

            let row = NSStackView(views: [icon, label, allowButton, closeButton])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = RX.Space.s3
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)
            addSubview(card)

            let tc = card.topAnchor.constraint(equalTo: topAnchor, constant: RX.Space.s2)
            topConstraint = tc
            NSLayoutConstraint.activate([
                tc,
                card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s2),
                card.centerXAnchor.constraint(equalTo: centerXAnchor),
                card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: RX.Space.s2),
                card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -RX.Space.s2),
                card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: RX.Space.s3),
                row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -RX.Space.s2),
                row.topAnchor.constraint(equalTo: card.topAnchor, constant: RX.Space.s2),
                row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -RX.Space.s2),
            ])

            applyShown(notice.shown, animated: false)
            cancellable = notice.$shown
                .removeDuplicates()
                .receive(on: RunLoop.main)
                .sink { [weak self] shown in
                    self?.applyShown(shown, animated: true)
                }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isHidden, alphaValue > 0.01 else { return nil }
            let local = convert(point, from: superview)
            return card.frame.contains(local) ? super.hitTest(point) : nil
        }

        private func applyShown(_ shown: Bool, animated: Bool) {
            if !animated {
                isHidden = !shown
                alphaValue = shown ? 1 : 0
                topConstraint?.constant = shown ? RX.Space.s2 : -24
                return
            }
            if shown {
                isHidden = false
                alphaValue = 0
                topConstraint?.constant = -24
                layoutSubtreeIfNeeded()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animator().alphaValue = 1
                    topConstraint?.animator().constant = RX.Space.s2
                }
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animator().alphaValue = 0
                    topConstraint?.animator().constant = -24
                }, completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.notice.shown else { return }
                        self.isHidden = true
                    }
                })
            }
        }

        @objc private func allowTapped() { notice.allowOnce() }
        @objc private func closeTapped() { notice.close() }
    }

    private struct RemoteClipboardSettingsMacBridge: NSViewRepresentable {
        func makeNSView(context _: Context) -> RemoteClipboardSettingsNSView {
            RemoteClipboardSettingsNSView()
        }

        func updateNSView(_: RemoteClipboardSettingsNSView, context _: Context) {}

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: RemoteClipboardSettingsNSView, context _: Context) -> CGSize? {
            let width = max(240, proposal.width ?? 520)
            guard width.isFinite else { return nil }
            let h = nsView.preferredHeight(forWidth: width)
            return CGSize(width: width, height: max(RX.formRowMinHeight, h))
        }
    }

    @MainActor
    private final class RemoteClipboardSettingsNSView: NSView {
        private let toggle = NSSwitch()
        private let titleText = ConfigLayout.tr("terminal.clipboard.setting.title", default: "Let programs copy to the clipboard")
        private let descText = ConfigLayout.tr(
            "terminal.clipboard.setting.description",
            default: "Programs in the terminal, such as tmux and Neovim on a server, can put text on the clipboard with OSC 52. When this is off, each copy is blocked and Tamio offers to allow it once. Programs can never read the clipboard."
        )

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            let title = NSTextField(labelWithString: titleText)
            title.font = RXNativeFont.body
            title.textColor = RXNativeColor.ink

            let desc = NSTextField(wrappingLabelWithString: descText)
            desc.font = RXNativeFont.help
            desc.textColor = RXNativeColor.inkSecondary
            desc.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let textStack = NSStackView(views: [title, desc])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 3

            toggle.controlSize = .small
            toggle.state = RemoteClipboardPreference.allowsWrite ? .on : .off
            toggle.target = self
            toggle.action = #selector(toggled)
            toggle.setContentHuggingPriority(.required, for: .horizontal)

            let row = NSStackView(views: [textStack, toggle])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = RX.Space.s3
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)

            NSLayoutConstraint.activate([
                heightAnchor.constraint(greaterThanOrEqualToConstant: RX.formRowMinHeight),
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(equalTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
                row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            ])
        }

        /// Measures wrapped height without mutating active constraints inside
        /// an AppKit layout pass (avoids `_postWindowNeedsUpdateConstraints` traps).
        func preferredHeight(forWidth width: CGFloat) -> CGFloat {
            let toggleWidth = max(28, toggle.intrinsicContentSize.width)
            let textWidth = max(80, width - toggleWidth - RX.Space.s3)
            let titleRect = (titleText as NSString).boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: RXNativeFont.body]
            )
            let descRect = (descText as NSString).boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: RXNativeFont.help]
            )
            return ceil(titleRect.height) + 3 + ceil(descRect.height) + 24
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        @objc private func toggled() {
            UserDefaults.standard.set(toggle.state == .on, forKey: RemoteClipboardPreference.allowsWriteKey)
        }
    }
#else
    private struct RemoteClipboardNoticeBarIOSBridge: UIViewRepresentable {
        let notice: RemoteClipboardNotice

        func makeUIView(context _: Context) -> RemoteClipboardNoticeBarUIView {
            RemoteClipboardNoticeBarUIView(notice: notice)
        }

        func updateUIView(_: RemoteClipboardNoticeBarUIView, context _: Context) {}
    }

    @MainActor
    final class RemoteClipboardNoticeBarUIView: UIView {
        private let notice: RemoteClipboardNotice
        private let card = UIView()
        private var cancellable: AnyCancellable?
        private var topConstraint: NSLayoutConstraint?

        init(notice: RemoteClipboardNotice) {
            self.notice = notice
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false

            card.backgroundColor = RXNativeColor.surface
            card.layer.cornerRadius = RX.Radius.lg
            card.layer.cornerCurve = .continuous
            card.layer.borderWidth = 0.75
            card.layer.borderColor = RXNativeColor.hairline.cgColor
            card.layer.shadowColor = UIColor.black.cgColor
            card.layer.shadowOpacity = 0.12
            card.layer.shadowRadius = 10
            card.layer.shadowOffset = CGSize(width: 0, height: 4)
            card.translatesAutoresizingMaskIntoConstraints = false

            let icon = UIImageView(image: UIImage(systemName: "doc.on.clipboard"))
            icon.tintColor = RXNativeColor.inkSecondary
            icon.setContentHuggingPriority(.required, for: .horizontal)

            let label = UILabel()
            label.text = ConfigLayout.tr("terminal.clipboard.blocked", default: "Blocked a program from copying to the clipboard")
            label.font = RXNativeFont.body
            label.textColor = RXNativeColor.ink
            label.numberOfLines = 0
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            var allowCfg = UIButton.Configuration.gray()
            allowCfg.title = ConfigLayout.tr("terminal.clipboard.allow_once", default: "Allow Once")
            allowCfg.buttonSize = .small
            let allowButton = UIButton(configuration: allowCfg, primaryAction: UIAction { [weak self] _ in
                self?.notice.allowOnce()
            })
            allowButton.setContentHuggingPriority(.required, for: .horizontal)

            let closeButton = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))) { [weak self] _ in
                self?.notice.close()
            })
            closeButton.tintColor = RXNativeColor.inkSecondary
            closeButton.accessibilityLabel = ConfigLayout.tr("terminal.clipboard.close", default: "Close")
            closeButton.setContentHuggingPriority(.required, for: .horizontal)

            let row = UIStackView(arrangedSubviews: [icon, label, allowButton, closeButton])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = RX.Space.s3
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)
            addSubview(card)

            let tc = card.topAnchor.constraint(equalTo: topAnchor, constant: RX.Space.s2)
            topConstraint = tc
            NSLayoutConstraint.activate([
                tc,
                card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s2),
                card.centerXAnchor.constraint(equalTo: centerXAnchor),
                card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: RX.Space.s2),
                card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -RX.Space.s2),
                card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: RX.Space.s3),
                row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -RX.Space.s2),
                row.topAnchor.constraint(equalTo: card.topAnchor, constant: RX.Space.s2),
                row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -RX.Space.s2),
            ])

            applyShown(notice.shown, animated: false)
            cancellable = notice.$shown
                .removeDuplicates()
                .receive(on: RunLoop.main)
                .sink { [weak self] shown in
                    self?.applyShown(shown, animated: true)
                }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard !isHidden, alpha > 0.01 else { return nil }
            let local = card.convert(point, from: self)
            return card.point(inside: local, with: event) ? super.hitTest(point, with: event) : nil
        }

        private func applyShown(_ shown: Bool, animated: Bool) {
            if !animated {
                isHidden = !shown
                alpha = shown ? 1 : 0
                topConstraint?.constant = shown ? RX.Space.s2 : -24
                return
            }
            if shown {
                isHidden = false
                alpha = 0
                topConstraint?.constant = -24
                layoutIfNeeded()
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    self.alpha = 1
                    self.topConstraint?.constant = RX.Space.s2
                    self.layoutIfNeeded()
                }
            } else {
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
                    self.alpha = 0
                    self.topConstraint?.constant = -24
                    self.layoutIfNeeded()
                }, completion: { [weak self] _ in
                    guard let self, !self.notice.shown else { return }
                    self.isHidden = true
                })
            }
        }
    }

    private struct RemoteClipboardSettingsIOSBridge: UIViewRepresentable {
        func makeUIView(context _: Context) -> RemoteClipboardSettingsUIView {
            RemoteClipboardSettingsUIView()
        }

        func updateUIView(_: RemoteClipboardSettingsUIView, context _: Context) {}

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: RemoteClipboardSettingsUIView, context _: Context) -> CGSize? {
            let width = max(240, proposal.width ?? 340)
            let fitted = uiView.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            return CGSize(width: width, height: max(RX.formRowMinHeight, fitted.height))
        }
    }

    @MainActor
    private final class RemoteClipboardSettingsUIView: UIView {
        private let toggle = UISwitch()

        override init(frame: CGRect) {
            super.init(frame: frame)
            let title = UILabel()
            title.text = ConfigLayout.tr("terminal.clipboard.setting.title", default: "Let programs copy to the clipboard")
            title.font = RXNativeFont.body
            title.textColor = RXNativeColor.ink
            title.numberOfLines = 0

            let desc = UILabel()
            desc.text = ConfigLayout.tr(
                "terminal.clipboard.setting.description",
                default: "Programs in the terminal, such as tmux and Neovim on a server, can put text on the clipboard with OSC 52. When this is off, each copy is blocked and Tamio offers to allow it once. Programs can never read the clipboard."
            )
            desc.font = RXNativeFont.help
            desc.textColor = RXNativeColor.inkSecondary
            desc.numberOfLines = 0

            let textStack = UIStackView(arrangedSubviews: [title, desc])
            textStack.axis = .vertical
            textStack.spacing = 3

            toggle.onTintColor = RXNativeColor.accent
            toggle.isOn = RemoteClipboardPreference.allowsWrite
            toggle.addTarget(self, action: #selector(toggled), for: .valueChanged)
            toggle.setContentHuggingPriority(.required, for: .horizontal)

            let row = UIStackView(arrangedSubviews: [textStack, toggle])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = RX.Space.s3
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)

            NSLayoutConstraint.activate([
                heightAnchor.constraint(greaterThanOrEqualToConstant: RX.formRowMinHeight),
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(equalTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
                row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        @objc private func toggled() {
            UserDefaults.standard.set(toggle.isOn, forKey: RemoteClipboardPreference.allowsWriteKey)
        }
    }
#endif
