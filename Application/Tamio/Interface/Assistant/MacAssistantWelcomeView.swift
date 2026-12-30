//
//  MacAssistantWelcomeView.swift
//  Tamio (macOS)
//
//  Pure AppKit fleet-aware welcome screen and provider onboarding hero for the
//  macOS AI Assistant, hosting only the provider brand badge assets from
//  `AssistantUI`.
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule

struct MacAssistantSetupView: View {
    let onManageProviders: () -> Void

    var body: some View {
        MacAssistantSetupBridge(onManageProviders: onManageProviders)
    }
}

private struct MacAssistantSetupBridge: NSViewRepresentable {
    let onManageProviders: () -> Void

    func makeNSView(context _: Context) -> MacAssistantSetupNSView {
        MacAssistantSetupNSView()
    }

    func updateNSView(_ nsView: MacAssistantSetupNSView, context _: Context) {
        nsView.onManageProviders = onManageProviders
    }
}

@MainActor
private final class MacAssistantSetupNSView: NSScrollView {
    var onManageProviders: (() -> Void)?
    private let card = RXNativeCardView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder

        let doc = FlippedWelcomeDocView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        documentView = doc

        card.cornerRadius = 18
        let badges = NSStackView()
        badges.orientation = .horizontal
        badges.alignment = .centerY
        badges.spacing = 10
        let featured: [AIProviderIconSource] = [
            .appleIntelligence,
            .resolve(for: AIProviderKind.anthropic),
            .resolve(for: AIProviderKind.openAI),
            .resolve(for: AIProviderKind.gemini),
            .resolve(for: AIProviderKind.deepSeek),
            .resolve(for: AIProviderKind.openRouter),
            .resolve(for: AIProviderKind.ollama),
        ]
        for source in featured {
            let badge = AIProviderBadgeNSView(source: source, size: 32)
            badge.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([badge.widthAnchor.constraint(equalToConstant: 32), badge.heightAnchor.constraint(equalToConstant: 32)])
            badges.addArrangedSubview(badge)
        }

        let title = NSTextField(labelWithString: String(localized: "Configure an AI Provider"))
        title.font = RXNativeFont.pageTitle
        title.textColor = RXNativeColor.ink
        title.alignment = .center

        let subtitle = NSTextField(wrappingLabelWithString: String(localized: "Connect Anthropic Claude, OpenAI, Gemini, DeepSeek, Ollama, or enable Apple Intelligence to inspect live fleet metrics and run approval-gated SSH tools."))
        subtitle.font = RXNativeFont.body
        subtitle.textColor = RXNativeColor.inkSecondary
        subtitle.alignment = .center
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        subtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 480).isActive = true

        let btn = RXNativeButton(
            title: String(localized: "Configure AI Provider…"),
            style: .primary,
            size: .large,
            systemImage: "slider.horizontal.3",
            target: self,
            action: #selector(manageTapped)
        )

        let stack = NSStackView(views: [badges, title, subtitle, btn])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        card.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(card)

        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: contentView.heightAnchor),
            card.centerXAnchor.constraint(equalTo: doc.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: doc.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: doc.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 36),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -36),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -32),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    @objc private func manageTapped() { onManageProviders?() }
}

// MARK: - Fleet-Aware Welcome View (Pure AppKit)

struct MacAssistantWelcomeView: View {
    @EnvironmentObject private var store: TamioStore
    @ObservedObject private var live = LiveStatusCenter.shared
    @Bindable var assistant: ServerAssistant
    @Bindable var providerStore: AIProviderStore
    @Bindable var skillStore: ServerOpsSkillStore
    let scopedCountLabel: String
    let onSelectPrompt: (String) -> Void
    let onTapScope: () -> Void
    let onTapModel: () -> Void
    let onTapSkills: () -> Void

    private var effectiveSelection: AIActiveSelection {
        assistant.effectiveSelection(for: assistant.activeConversationID)
    }

    private var iconSource: MacAIProviderIconSource {
        MacAIProviderIconSource.from(selection: effectiveSelection, store: providerStore)
    }

    private var scopedMachines: [RDMachine] {
        assistant.resolvedScopedMachines(for: assistant.activeConversationID)
    }

    private var onlineScopedCount: Int {
        scopedMachines.filter { live.session(for: $0.id)?.phase == .connected }.count
    }

    private var quickSkills: [ServerOpsSkill] {
        let pinnedIDs = assistant.pinnedSkillIDs
        let enabled = skillStore.enabledSkills
        let pinned = enabled.filter { pinnedIDs.contains($0.id) }
        let others = enabled.filter { !pinnedIDs.contains($0.id) }
        return Array((pinned + others).prefix(6))
    }

    var body: some View {
        MacAssistantWelcomeBridge(
            iconSource: iconSource,
            hasMachines: !store.machineGroup.machines.isEmpty,
            scopedCountLabel: scopedCountLabel,
            onlineScopedCount: onlineScopedCount,
            modelLabel: {
                let m = assistant.activeModelLabel()
                return m.isEmpty ? assistant.activeProviderLabel : m
            }(),
            quickSkills: quickSkills,
            pinnedSkillIDs: assistant.pinnedSkillIDs,
            totalEnabledSkills: skillStore.enabledSkills.count,
            onSelectPrompt: onSelectPrompt,
            onTapScope: onTapScope,
            onTapModel: onTapModel,
            onTapSkills: onTapSkills
        )
    }
}

private struct MacAssistantWelcomeBridge: NSViewRepresentable {
    let iconSource: MacAIProviderIconSource
    let hasMachines: Bool
    let scopedCountLabel: String
    let onlineScopedCount: Int
    let modelLabel: String
    let quickSkills: [ServerOpsSkill]
    let pinnedSkillIDs: Set<String>
    let totalEnabledSkills: Int
    let onSelectPrompt: (String) -> Void
    let onTapScope: () -> Void
    let onTapModel: () -> Void
    let onTapSkills: () -> Void

    func makeNSView(context _: Context) -> MacAssistantWelcomeNSView {
        MacAssistantWelcomeNSView()
    }

    func updateNSView(_ nsView: MacAssistantWelcomeNSView, context _: Context) {
        nsView.onSelectPrompt = onSelectPrompt
        nsView.onTapScope = onTapScope
        nsView.onTapModel = onTapModel
        nsView.onTapSkills = onTapSkills
        nsView.configure(
            iconSource: iconSource,
            hasMachines: hasMachines,
            scopedCountLabel: scopedCountLabel,
            onlineScopedCount: onlineScopedCount,
            modelLabel: modelLabel,
            quickSkills: quickSkills,
            pinnedSkillIDs: pinnedSkillIDs,
            totalEnabledSkills: totalEnabledSkills
        )
    }
}

@MainActor
private final class MacAssistantWelcomeNSView: NSScrollView {
    var onSelectPrompt: ((String) -> Void)?
    var onTapScope: (() -> Void)?
    var onTapModel: (() -> Void)?
    var onTapSkills: (() -> Void)?

    private let badgeView = AIProviderBadgeNSView(source: .appleIntelligence, size: 44)
    private let scopePill = WelcomePillButton()
    private let modelPill = WelcomePillButton()
    private let skillsContainer = NSStackView()
    private let skillsCountButton = WelcomeActionButton(title: "", action: {})
    private let skillsFlow = WelcomeSkillsFlowView()
    private var lastSig = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder

        let doc = FlippedWelcomeDocView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        documentView = doc

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([badgeView.widthAnchor.constraint(equalToConstant: 44), badgeView.heightAnchor.constraint(equalToConstant: 44)])

        let headline = NSTextField(labelWithString: String(localized: "How can I help with your fleet?"))
        headline.font = .systemFont(ofSize: 24, weight: .bold)
        headline.textColor = RXNativeColor.ink
        headline.alignment = .center

        let sub = NSTextField(wrappingLabelWithString: String(localized: "Inspect live telemetry, troubleshoot services, and execute approval-gated SSH operations across servers."))
        sub.font = RXNativeFont.body
        sub.textColor = RXNativeColor.inkSecondary
        sub.alignment = .center
        sub.translatesAutoresizingMaskIntoConstraints = false
        sub.widthAnchor.constraint(lessThanOrEqualToConstant: 500).isActive = true

        scopePill.onTap = { [weak self] in self?.onTapScope?() }
        modelPill.onTap = { [weak self] in self?.onTapModel?() }

        let pillsRow = NSStackView(views: [scopePill, modelPill])
        pillsRow.orientation = .horizontal
        pillsRow.alignment = .centerY
        pillsRow.spacing = 8

        let card1 = makePromptCard(
            title: String(localized: "Fleet Health Check"),
            subtitle: String(localized: "CPU, memory, disk & load anomalies across servers"),
            icon: "heart.text.square",
            tint: RXNativeColor.success,
            prompt: "Run a fleet health check across my servers: summarize CPU, memory, disk usage, load average, and flag any anomalies."
        )
        let card2 = makePromptCard(
            title: String(localized: "Disk & Log Audit"),
            subtitle: String(localized: "Largest directories, journalctl & Docker space"),
            icon: "internaldrive",
            tint: .systemOrange,
            prompt: "Check disk usage across my servers and find the largest directories, systemd journal size, and reclaimable Docker space."
        )
        let card3 = makePromptCard(
            title: String(localized: "Docker Fleet Audit"),
            subtitle: String(localized: "Exited, restarting & unhealthy containers"),
            icon: "shippingbox",
            tint: RXNativeColor.series2,
            prompt: "Check Docker containers across my servers and highlight any exited, restarting, or unhealthy containers."
        )
        let card4 = makePromptCard(
            title: String(localized: "Security & SSH Baseline"),
            subtitle: String(localized: "Listening ports, SSH policy & failed logins"),
            icon: "lock.shield",
            tint: RXNativeColor.accent,
            prompt: "Audit open listening ports, SSH authentication policy, and recent failed login attempts across my servers."
        )

        let rowTop = NSStackView(views: [card1, card2])
        rowTop.orientation = .horizontal
        rowTop.distribution = .fillEqually
        rowTop.spacing = 12
        let rowBot = NSStackView(views: [card3, card4])
        rowBot.orientation = .horizontal
        rowBot.distribution = .fillEqually
        rowBot.spacing = 12
        let grid = NSStackView(views: [rowTop, rowBot])
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 12
        grid.translatesAutoresizingMaskIntoConstraints = false

        let skillsLabel = NSTextField(labelWithString: String(localized: "Ops Skills").uppercased())
        skillsLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        skillsLabel.textColor = RXNativeColor.inkSecondary
        skillsCountButton.isBordered = false
        skillsCountButton.bezelStyle = .inline
        skillsCountButton.font = .systemFont(ofSize: 11, weight: .medium)
        skillsCountButton.contentTintColor = RXNativeColor.inkSecondary
        skillsCountButton.setAction { [weak self] in self?.onTapSkills?() }
        let skillsHeader = NSStackView(views: [skillsLabel, NSView(), skillsCountButton])
        skillsHeader.orientation = .horizontal
        skillsHeader.alignment = .centerY

        skillsFlow.translatesAutoresizingMaskIntoConstraints = false

        skillsContainer.orientation = .vertical
        skillsContainer.alignment = .leading
        skillsContainer.spacing = 10
        skillsContainer.addArrangedSubview(skillsHeader)
        skillsContainer.addArrangedSubview(skillsFlow)

        let stack = NSStackView(views: [badgeView, headline, sub, pillsRow, grid, skillsContainer])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        stack.setCustomSpacing(24, after: pillsRow)
        stack.setCustomSpacing(22, after: grid)
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        let centerY = stack.centerYAnchor.constraint(equalTo: doc.centerYAnchor)
        centerY.priority = .defaultHigh

        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: contentView.heightAnchor),
            stack.centerXAnchor.constraint(equalTo: doc.centerXAnchor),
            centerY,
            stack.topAnchor.constraint(greaterThanOrEqualTo: doc.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 740),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: doc.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -28),
            grid.widthAnchor.constraint(equalTo: stack.widthAnchor),
            rowTop.widthAnchor.constraint(equalTo: grid.widthAnchor),
            rowBot.widthAnchor.constraint(equalTo: grid.widthAnchor),
            skillsContainer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            skillsHeader.widthAnchor.constraint(equalTo: skillsContainer.widthAnchor),
            skillsFlow.widthAnchor.constraint(equalTo: skillsContainer.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(
        iconSource: MacAIProviderIconSource,
        hasMachines: Bool,
        scopedCountLabel: String,
        onlineScopedCount: Int,
        modelLabel: String,
        quickSkills: [ServerOpsSkill],
        pinnedSkillIDs: Set<String>,
        totalEnabledSkills: Int
    ) {
        let sig = "\(hasMachines)|\(scopedCountLabel)|\(onlineScopedCount)|\(modelLabel)|\(totalEnabledSkills)|" + quickSkills.map { "\($0.id):\(pinnedSkillIDs.contains($0.id))" }.joined(separator: ",")
        guard sig != lastSig else { return }
        lastSig = sig

        badgeView.configure(source: iconSource, size: 44)

        scopePill.isHidden = !hasMachines
        let scopeTitle = onlineScopedCount > 0 ? "\(scopedCountLabel) · \(onlineScopedCount) online" : scopedCountLabel
        scopePill.configure(title: scopeTitle, dotColor: onlineScopedCount > 0 ? RXNativeColor.success : RXNativeColor.inkTertiary)
        let modelIconSource = AIModelVendor.detect(for: modelLabel).brandKind.map { AIProviderIconSource.resolve(for: $0) }
        modelPill.configure(title: modelLabel, dotColor: nil, iconSource: modelIconSource)

        skillsContainer.isHidden = quickSkills.isEmpty
        skillsCountButton.title = String(localized: "Browse all (\(totalEnabledSkills))") + " ›"
        var pillButtons: [NSView] = []
        for skill in quickSkills {
            let isPinned = pinnedSkillIDs.contains(skill.id)
            let symName = isPinned ? "pin.fill" : skill.opsCategory.systemImage
            let btn = WelcomeSkillPillButton(title: skill.name, systemImage: symName, isPinned: isPinned) { [weak self] in
                self?.onSelectPrompt?(skill.effectiveRunPrompt)
            }
            btn.toolTip = skill.description
            pillButtons.append(btn)
        }
        skillsFlow.setItems(pillButtons)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        skillsFlow.invalidateIntrinsicContentSize()
    }

    private func makePromptCard(title: String, subtitle: String, icon: String, tint: NSColor, prompt: String) -> NSView {
        WelcomePromptCardNSView(title: title, subtitle: subtitle, icon: icon, tint: tint) { [weak self] in
            self?.onSelectPrompt?(prompt)
        }
    }
}

private final class FlippedWelcomeDocView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class WelcomeSkillsFlowView: NSView {
    private var items: [NSView] = []
    private let hSpacing: CGFloat = 8
    private let vSpacing: CGFloat = 8
    private var lastLayoutWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    func setItems(_ views: [NSView]) {
        for sub in subviews { sub.removeFromSuperview() }
        items = views
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        lastLayoutWidth = 0
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func computeLayout(for width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let maxW = max(120, width)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        var frames: [CGRect] = []
        for view in items {
            let size = view.intrinsicContentSize
            let w = min(maxW, ceil(size.width))
            let h = ceil(size.height)
            if x > 0, x + w > maxW {
                x = 0
                y += rowH + vSpacing
                rowH = 0
            }
            frames.append(CGRect(x: x, y: y, width: w, height: h))
            x += w + hSpacing
            rowH = max(rowH, h)
        }
        return (frames, y + rowH)
    }

    override var intrinsicContentSize: NSSize {
        let w = bounds.width > 10 ? bounds.width : 740
        return NSSize(width: NSView.noIntrinsicMetric, height: computeLayout(for: w).height)
    }

    override func layout() {
        super.layout()
        let layout = computeLayout(for: bounds.width)
        for (view, frame) in zip(items, layout.frames) {
            view.frame = frame
        }
        if abs(bounds.width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}

@MainActor
private final class WelcomeSkillPillButton: RXNativeButton {
    private let handler: () -> Void

    init(title: String, systemImage: String, isPinned: Bool, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, style: isPinned ? .tonal : .secondary, size: .small, systemImage: systemImage, target: nil, action: nil)
        customHeight = 28
        horizontalPaddingOverride = 12
        target = self
        self.action = #selector(fire)
    }

    @objc private func fire() { handler() }
}

@MainActor
private final class WelcomePillButton: RXNativeCardView {
    var onTap: (() -> Void)?
    private let iconView = AIProviderInlineIconNSView(size: 12)
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cornerRadius = 14
        iconView.isHidden = true
        NSLayoutConstraint.activate([iconView.widthAnchor.constraint(equalToConstant: 12), iconView.heightAnchor.constraint(equalToConstant: 12)])
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.25
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 6.5), dot.heightAnchor.constraint(equalToConstant: 6.5)])

        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = RXNativeColor.ink

        let chev = NSImageView()
        let img = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        img?.isTemplate = true
        chev.image = img
        chev.symbolConfiguration = .init(pointSize: 8.5, weight: .semibold)
        chev.contentTintColor = RXNativeColor.inkTertiary
        chev.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([chev.widthAnchor.constraint(equalToConstant: 10), chev.heightAnchor.constraint(equalToConstant: 10)])

        let row = NSStackView(views: [iconView, dot, label, chev])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configure(title: String, dotColor: NSColor?, iconSource: AIProviderIconSource? = nil) {
        label.stringValue = title
        if let iconSource {
            iconView.configure(source: iconSource, size: 12)
            iconView.isHidden = false
            dot.isHidden = true
        } else {
            iconView.isHidden = true
            if let dotColor {
                dot.isHidden = false
                dot.layer?.backgroundColor = dotColor.cgColor
            } else {
                dot.isHidden = true
            }
        }
    }

    override func mouseDown(with _: NSEvent) { onTap?() }
}

@MainActor
private final class WelcomePromptCardNSView: RXNativeCardView {
    private let tint: NSColor
    private let action: () -> Void
    private let arrow = NSImageView()
    private var tracking: NSTrackingArea?
    private var isHovered = false

    init(title: String, subtitle: String, icon: String, tint: NSColor, action: @escaping () -> Void) {
        self.tint = tint
        self.action = action
        super.init(frame: .zero)
        cornerRadius = 14

        let iconBox = NSView()
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 10
        iconBox.layer?.cornerCurve = .continuous
        iconBox.layer?.borderWidth = 0.5
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([iconBox.widthAnchor.constraint(equalToConstant: 34), iconBox.heightAnchor.constraint(equalToConstant: 34)])

        let iv = NSImageView()
        let img = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        img?.isTemplate = true
        iv.image = img
        iv.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        iv.contentTintColor = tint
        iv.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(iv)
        NSLayoutConstraint.activate([
            iv.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
        ])

        let tLbl = NSTextField(labelWithString: title)
        tLbl.font = RXNativeFont.bodyStrong
        tLbl.textColor = RXNativeColor.ink
        let sLbl = NSTextField(wrappingLabelWithString: subtitle)
        sLbl.font = RXNativeFont.help
        sLbl.textColor = RXNativeColor.inkSecondary
        let textStack = NSStackView(views: [tLbl, sLbl])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 4

        let aImg = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
        aImg?.isTemplate = true
        arrow.image = aImg
        arrow.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        arrow.contentTintColor = tint
        arrow.alphaValue = 0

        let row = NSStackView(views: [iconBox, textStack, NSView(), arrow])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])

        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconBox.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
            iconBox.layer?.borderColor = tint.withAlphaComponent(0.22).cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        updateColors()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            arrow.animator().alphaValue = 1
        }
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        updateColors()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            arrow.animator().alphaValue = 0
        }
    }

    override func updateColors() {
        super.updateColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderWidth = isHovered ? 1 : 0.75
            layer?.borderColor = (isHovered ? tint.withAlphaComponent(0.45) : RXNativeColor.hairline).cgColor
        }
    }

    override func mouseDown(with _: NSEvent) { action() }
}

@MainActor
private final class WelcomeActionButton: NSButton {
    private var handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        self.title = title
        target = self
        self.action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func setAction(_ action: @escaping () -> Void) { handler = action }
    @objc private func fire() { handler() }
}
