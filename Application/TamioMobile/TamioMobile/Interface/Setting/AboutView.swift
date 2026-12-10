//
//  AboutView.swift
//  TamioMobile
//
//  Apple-native About screen aligned with macOS Settings › About and Apple HIG:
//  - Interactive app icon header with ambient glow, version copy pill, and
//    compact capability tags
//  - Release info (What's New, Release Notes, Copy System Info)
//  - Uniform 30pt squircle badges across Capabilities, Connect, Special Thanks,
//    and Legal (Privacy Policy, License, EULA)
//  - Interactive Made-With-Love footer + copyright
//

import SwiftUI
import TamioDesign
import UIKit

// MARK: - About Screen

struct AboutView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var updateBadge = MobileUpdateBadgeStore.shared
    @State private var loveCount = 0
    @State private var showingWhatsNew = false
    @State private var copiedDiagnostics = false

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? WhatsNewCatalog.currentAppVersion
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    private var diagnosticsString: String {
        let version = (buildNumber == shortVersion || buildNumber.isEmpty) ? shortVersion : "\(shortVersion) (\(buildNumber))"
        let device = UIDevice.current
        return "Tamio \(version) · \(device.systemName) \(device.systemVersion) (\(device.model))"
    }

    var body: some View {
        Form {
            Section {
                AboutHeaderView(
                    shortVersion: shortVersion,
                    buildNumber: buildNumber,
                    diagnosticsString: diagnosticsString
                )
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 4, trailing: 16))

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tamio is a native SSH client and AI-powered server operations hub for iOS, iPadOS, and macOS—combining a GPU-accelerated Ghostty terminal, 4K 3D Globe fleet overview, agentless live telemetry with animated charts, concurrent SFTP, end-to-end encrypted iCloud sync, and an in-app AI Fleet Assistant.")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Actively developed on top of missuo/tamio with non-jailbreak iGhostVT mobile terminal ergonomics, Apple Shortcuts, and Live Activities.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            } header: {
                Text("Overview")
            }

            Section {
                Button {
                    HapticsPreference.impact()
                    showingWhatsNew = true
                } label: {
                    HStack(spacing: 12) {
                        AppleFeatureBadge(systemImage: "sparkles", tint: .indigo, size: 30)
                            .accessibilityHidden(true)

                        Text("What’s New")
                            .font(.body)
                            .foregroundStyle(Color(uiColor: .label))
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                        Spacer(minLength: 8)

                        Text("v\(WhatsNewCatalog.currentAppVersion)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 1)
                }

                Button {
                    HapticsPreference.impact()
                    MobileUpdateCenter.shared.checkNow()
                } label: {
                    HStack(spacing: 12) {
                        AppleFeatureBadge(systemImage: "arrow.down.circle.fill", tint: .rxAccent, size: 30)
                            .accessibilityHidden(true)

                        Text("Software Update")
                            .font(.body)
                            .foregroundStyle(Color(uiColor: .label))
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                        Spacer(minLength: 8)

                        if let available = updateBadge.available {
                            Text("v\(available)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.rxAccent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.rxAccent.opacity(0.14), in: Capsule(style: .circular))
                        }

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 1)
                }

                AboutLinkRow(
                    link: AboutLinkItem(
                        title: String(localized: "Release Notes"),
                        subtitle: "github.com/zxfccmm4/tamio/releases",
                        icon: .symbol("doc.plaintext.fill", tint: .blue),
                        url: URL(string: "https://github.com/zxfccmm4/tamio/releases")
                    )
                )

                Button {
                    UIPasteboard.general.string = diagnosticsString
                    HapticsPreference.impact()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        copiedDiagnostics = true
                    }
                } label: {
                    HStack(spacing: 12) {
                        AppleFeatureBadge(
                            systemImage: copiedDiagnostics ? "checkmark.circle.fill" : "cpu.fill",
                            tint: copiedDiagnostics ? .green : .teal,
                            size: 30
                        )
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Copy System Info")
                                .font(.body)
                                .foregroundStyle(Color(uiColor: .label))
                            Text(diagnosticsString)
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                        Spacer(minLength: 8)

                        if copiedDiagnostics {
                            Text("Copied")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        } else {
                            Image(systemName: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .task(id: copiedDiagnostics) {
                    guard copiedDiagnostics else { return }
                    try? await Task.sleep(for: .seconds(1.6))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        copiedDiagnostics = false
                    }
                }
            } header: {
                Text("Release")
            }

            Section("Core Capabilities") {
                ForEach(TamioCapability.all) { capability in
                    NavigationLink {
                        AboutCapabilityDetailView(capability: capability)
                    } label: {
                        capabilityRow(capability)
                    }
                }
            }

            Section("Connect") {
                ForEach(AboutLinkItem.social) { link in
                    AboutLinkRow(link: link)
                }
            }

            Section("Special Thanks") {
                ForEach(AboutLinkItem.acknowledgements) { link in
                    AboutLinkRow(link: link)
                }
            }

            Section {
                NavigationLink {
                    TamioPrivacyPolicyView()
                } label: {
                    HStack(spacing: 12) {
                        AppleFeatureBadge(systemImage: "hand.raised.fill", tint: .blue, size: 30)
                            .accessibilityHidden(true)

                        Text("Privacy Policy")
                            .font(.body)
                            .foregroundStyle(.primary)
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    .padding(.vertical, 1)
                }

                NavigationLink {
                    LicenseView()
                } label: {
                    HStack(spacing: 12) {
                        AppleFeatureBadge(systemImage: "doc.text.fill", tint: .indigo, size: 30)
                            .accessibilityHidden(true)

                        Text("License")
                            .font(.body)
                            .foregroundStyle(.primary)
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    .padding(.vertical, 1)
                }

                NavigationLink {
                    AboutAgreementView()
                } label: {
                    HStack(spacing: 12) {
                        AppleFeatureBadge(systemImage: "checkmark.seal.fill", tint: .teal, size: 30)
                            .accessibilityHidden(true)

                        Text("End User License Agreement")
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    .padding(.vertical, 1)
                }
            } header: {
                Text("Legal")
            } footer: {
                Text("Your SSH credentials, private keys, and AI API keys stay strictly in your device Keychain.")
            }

            Section {
                VStack(spacing: 6) {
                    madeByButton
                    Text("© 2026 MOE AI LLC · MIT License")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 10, trailing: 16))
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingWhatsNew) {
            MobileWhatsNewSheet(showsCloseButton: true)
        }
    }

    private func capabilityRow(_ capability: TamioCapability) -> some View {
        HStack(spacing: 12) {
            AppleFeatureBadge(systemImage: capability.systemImage, tint: capability.tint, size: 30)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(capability.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(capability.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .padding(.vertical, 1)
    }

    private var madeByButton: some View {
        Button {
            loveCount += 1
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(.red)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : loveCount)
                Text("Made with love by Steve")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: loveCount)
    }
}

// MARK: - Header View

private struct AboutHeaderView: View {
    let shortVersion: String
    let buildNumber: String
    let diagnosticsString: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric private var logoSize: CGFloat = 86

    @State private var iconTapCount = 0
    @State private var iconWiggling = false
    @State private var copyTrigger = 0
    @State private var copiedVersion = false

    private var formattedVersion: String {
        let base = (buildNumber == shortVersion || buildNumber.isEmpty) ? shortVersion : "\(shortVersion) (\(buildNumber))"
        #if DEBUG
            return "\(base) · Debug"
        #else
            return base
        #endif
    }

    private var versionString: String {
        String(localized: "Version \(formattedVersion)")
    }

    private let highlights: [(label: String, tint: Color)] = [
        ("Ghostty", .indigo),
        ("3D Globe", .green),
        ("AI + MCP", .purple),
        ("E2E Sync", .teal),
    ]

    var body: some View {
        let clampedLogoSize = min(logoSize, 112)
        let cornerRadius = clampedLogoSize * 0.2237

        VStack(spacing: 8) {
            Button {
                iconTapCount += 1
                guard !reduceMotion else { return }
                withAnimation(.spring(duration: 0.22, bounce: 0.5)) {
                    iconWiggling = true
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.14),
                                    Color.clear,
                                ],
                                center: .center,
                                startRadius: clampedLogoSize * 0.15,
                                endRadius: clampedLogoSize * 0.66
                            )
                        )
                        .frame(width: clampedLogoSize * 1.38, height: clampedLogoSize * 1.38)

                    Image("TamioLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: clampedLogoSize, height: clampedLogoSize)
                        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.6)
                        }
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 12, y: 5)
                        .rotationEffect(.degrees(iconWiggling && !reduceMotion ? 8 : 0))
                        .scaleEffect(iconWiggling && !reduceMotion ? 1.04 : 1.0)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            .sensoryFeedback(.impact(flexibility: .soft), trigger: iconTapCount)
            .task(id: iconTapCount) {
                guard iconTapCount > 0, !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.45, bounce: 0.55)) {
                    iconWiggling = false
                }
            }

            VStack(spacing: 4) {
                Text("Tamio")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)

                Text("Native SSH Client & AI Fleet Ops")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                copyVersion()
            } label: {
                HStack(spacing: 6) {
                    Text(versionString)
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Image(systemName: copiedVersion ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(copiedVersion ? Color.green : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))

                    if copiedVersion {
                        Text("Copied")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        copiedVersion ? Color.green.opacity(0.45) : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                        lineWidth: 0.6
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    copyVersion()
                } label: {
                    Label("Copy Version", systemImage: "doc.on.doc")
                }
                Button {
                    UIPasteboard.general.string = diagnosticsString
                    copyTrigger += 1
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        copiedVersion = true
                    }
                } label: {
                    Label("Copy System Info", systemImage: "cpu")
                }
            }
            .accessibilityLabel("\(versionString), \(String(localized: "Copy"))")
            .sensoryFeedback(.success, trigger: copyTrigger)
            .padding(.top, 2)

            HStack(spacing: 6) {
                ForEach(highlights, id: \.label) { item in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.tint)
                            .frame(width: 5, height: 5)
                        Text(item.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 0.5)
                    )
                    .fixedSize()
                }
            }
            .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .task(id: copyTrigger) {
            guard copyTrigger > 0 else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                copiedVersion = false
            }
        }
    }

    private func copyVersion() {
        UIPasteboard.general.string = "Tamio \(formattedVersion)"
        copyTrigger += 1
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            copiedVersion = true
        }
    }
}

// MARK: - Capabilities Model & Detail View

private struct TamioCapability: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let highlights: [String]
    let systemImage: String
    let tint: Color
    let docsURL: URL?

    static var all: [TamioCapability] {
        [
            TamioCapability(
                id: "terminal",
                title: String(localized: "Ghostty Terminal"),
                subtitle: String(localized: "GPU-accelerated SSH shell with themes, flight animation & keyboard bar"),
                detail: String(localized: "Powered by the native Ghostty terminal engine with full truecolor, Nerd Fonts, themes, scrollback search, 3D Earth SSH flight animation, customizable touch keyboard bar, and Live Activities."),
                highlights: [
                    String(localized: "Persistent ZStack tabs with zero-flicker switching & thumbnails"),
                    String(localized: "Apple Shortcuts, iPad multi-window & auto-reconnect"),
                ],
                systemImage: "terminal.fill",
                tint: .indigo,
                docsURL: URL(string: "https://ghostty.org/docs")
            ),
            TamioCapability(
                id: "monitor",
                title: String(localized: "3D Globe & Live Monitor"),
                subtitle: String(localized: "4K NASA globe, 4 card styles & agentless CPU, RAM, disk, net & Docker"),
                detail: String(localized: "Visualize your entire fleet on a 4K NASA 3D Globe or 360° flat map and read live telemetry directly over SSH without installing any daemon—covering 4 Home card styles, animated 6-chart history, per-mount disk I/O, processes, and Docker containers."),
                highlights: [
                    String(localized: "Zero server-side agent installation required"),
                    String(localized: "Animated real-time Charts for CPU, RAM/Swap, Disk, Procs, Net & TCP/UDP"),
                ],
                systemImage: "globe.asia.australia.fill",
                tint: .green,
                docsURL: URL(string: "https://github.com/zxfccmm4/tamio")
            ),
            TamioCapability(
                id: "assistant",
                title: String(localized: "AI Fleet Assistant"),
                subtitle: String(localized: "Multi-provider AI Copilot & approval-gated MCP server ops"),
                detail: String(localized: "Built directly on Tamio's MCP tool engine with Apple Intelligence, OpenAI, Claude, Gemini, DeepSeek, Ollama, live SSH terminal Copilot, and built-in ops skills to audit and manage servers in parallel."),
                highlights: [
                    String(localized: "Every command and host change requires explicit inline approval"),
                    String(localized: "Server passwords and SSH private keys are never sent to AI"),
                ],
                systemImage: "sparkles",
                tint: .purple,
                docsURL: URL(string: "https://github.com/zxfccmm4/tamio")
            ),
            TamioCapability(
                id: "sftp",
                title: String(localized: "SFTP File Manager"),
                subtitle: String(localized: "Dual-pane browser, code editor & concurrent transfer queue"),
                detail: String(localized: "Browse remote filesystems alongside local Files documents, edit server configs with syntax highlighting, and queue concurrent uploads and downloads with conflict handling."),
                highlights: [
                    String(localized: "Dual-pane split view on iPad and concurrent transfer queue"),
                    String(localized: "Built-in syntax-highlighted remote file editor"),
                ],
                systemImage: "folder.fill",
                tint: .blue,
                docsURL: URL(string: "https://tamio.sh")
            ),
            TamioCapability(
                id: "security",
                title: String(localized: "Encrypted Sync & Security"),
                subtitle: String(localized: "End-to-end iCloud sync, AES-256-GCM backup, Keychain & Face ID lock"),
                detail: String(localized: "Credentials are encrypted on device and stored in Apple Keychain. Protect sessions with Face ID / Passcode lock, encrypted backup export/import, app-switcher blur, and strict SSH host key verification."),
                highlights: [
                    String(localized: "Zero-knowledge encrypted iCloud sync across Mac, iPhone, and iPad"),
                    String(localized: "Face ID lock and per-host known_hosts verification"),
                ],
                systemImage: "lock.shield.fill",
                tint: .teal,
                docsURL: URL(string: "https://tamio.sh")
            ),
            TamioCapability(
                id: "network",
                title: String(localized: "Port Forward & Ghost Remote"),
                subtitle: String(localized: "Local, remote & SOCKS5 SSH tunnels plus LAN terminal discovery"),
                detail: String(localized: "Create local, remote, and dynamic SOCKS5 SSH port forwards on the go, and discover or connect to Ghost Remote sessions over your local network or relay profiles."),
                highlights: [
                    String(localized: "One-tap local, remote, and SOCKS5 SSH tunnel management"),
                    String(localized: "Bonjour LAN discovery and .vtrpsc relay import"),
                ],
                systemImage: "arrow.left.arrow.right.circle.fill",
                tint: .orange,
                docsURL: URL(string: "https://github.com/zxfccmm4/tamio")
            ),
        ]
    }
}

private struct AboutCapabilityDetailView: View {
    let capability: TamioCapability
    @ScaledMetric private var emblemSize: CGFloat = 56

    var body: some View {
        let clamped = min(emblemSize, 72)

        Form {
            Section {
                VStack(spacing: 8) {
                    AppleFeatureBadge(systemImage: capability.systemImage, tint: capability.tint, size: clamped)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)

                    Text(capability.title)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)

                    Text(capability.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))

            Section("Overview") {
                Text(capability.detail)
                    .font(.body)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Highlights") {
                ForEach(capability.highlights, id: \.self) { highlight in
                    Label {
                        Text(highlight)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(capability.tint)
                    }
                }
            }

            if let docsURL = capability.docsURL {
                Section("Resources") {
                    AboutLinkRow(
                        link: AboutLinkItem(
                            title: String(localized: "Learn More"),
                            subtitle: docsURL.host(),
                            icon: .symbol("safari.fill", tint: .blue),
                            url: docsURL
                        )
                    )
                }
            }
        }
        .appleGroupedBackground()
        .navigationTitle(capability.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Link Item & Row

private struct AboutLinkItem: Identifiable {
    enum Icon {
        case asset(String)
        case github
        case symbol(String, tint: Color)
    }

    let title: String
    var subtitle: String? = nil
    let icon: Icon
    let url: URL?

    var id: String { title }

    static var social: [AboutLinkItem] {
        [
            AboutLinkItem(
                title: String(localized: "Website"),
                subtitle: "tamio.sh",
                icon: .symbol("safari.fill", tint: .indigo),
                url: URL(string: "https://tamio.sh")
            ),
            AboutLinkItem(
                title: String(localized: "Follow on X"),
                subtitle: "@st7evechou",
                icon: .asset("symbol.twitter.icon"),
                url: URL(string: "https://twitter.com/st7evechou")
            ),
            AboutLinkItem(
                title: String(localized: "Join Telegram"),
                subtitle: "@st7eve",
                icon: .asset("Telegramicon"),
                url: URL(string: "https://t.me/st7eve")
            ),
            AboutLinkItem(
                title: String(localized: "Send Feedback"),
                subtitle: "zxfccmm@gmail.com",
                icon: .asset("Mail"),
                url: URL(string: "mailto:zxfccmm@gmail.com?subject=Feedback%20for%20Tamio")
            ),
            AboutLinkItem(
                title: String(localized: "GitHub Repository"),
                subtitle: "zxfccmm4/tamio",
                icon: .github,
                url: URL(string: "https://github.com/zxfccmm4/tamio")
            ),
            AboutLinkItem(
                title: String(localized: "Report a Problem"),
                subtitle: "github.com/zxfccmm4/tamio/issues",
                icon: .symbol("ladybug.fill", tint: .orange),
                url: URL(string: "https://github.com/zxfccmm4/tamio/issues")
            ),
        ]
    }

    static var acknowledgements: [AboutLinkItem] {
        [
            AboutLinkItem(
                title: String(localized: "Upstream Repository"),
                subtitle: String(localized: "missuo/tamio — Original Tamio macOS & Foundation project (MIT)"),
                icon: .github,
                url: URL(string: "https://github.com/missuo/tamio")
            ),
            AboutLinkItem(
                title: String(localized: "Contributors"),
                subtitle: "@zxfccmm4 · @mizorewww · @missuo · @Lakr233 · @sarkrui · @SukkaW · @thedavidweng · @delete-cloud · @FahimFBA · @NyaMisty · @FaiChou · @dong4j · @pengpercy",
                icon: .symbol("person.2.fill", tint: .blue),
                url: URL(string: "https://github.com/zxfccmm4/tamio/graphs/contributors")
            ),
            AboutLinkItem(
                title: "Ghostty",
                subtitle: String(localized: "Native GPU terminal engine & theme catalog (MIT)"),
                icon: .symbol("terminal.fill", tint: .indigo),
                url: URL(string: "https://ghostty.org")
            ),
            AboutLinkItem(
                title: "libssh2 & NSRemoteShell",
                subtitle: String(localized: "Native SSH2 & SFTP transport layer"),
                icon: .symbol("lock.fill", tint: .green),
                url: URL(string: "https://libssh2.org")
            ),
            AboutLinkItem(
                title: "catussh · Rayon · iGhostVT",
                subtitle: String(localized: "Upstream lineage & mobile terminal UX inspiration"),
                icon: .symbol("sparkles", tint: .purple),
                url: URL(string: "https://github.com/owngoal-dev/iGhostVT")
            ),
            AboutLinkItem(
                title: "NASA Blue & Black Marble",
                subtitle: String(localized: "Public-domain 4K Earth imagery for the 3D Globe & flat map"),
                icon: .symbol("globe.americas.fill", tint: .teal),
                url: URL(string: "https://visibleearth.nasa.gov")
            ),
        ]
    }
}

private struct AboutLinkRow: View {
    let link: AboutLinkItem

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let url = link.url {
            Link(destination: url) {
                HStack(spacing: 12) {
                    icon
                        .frame(width: 30, height: 30)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(link.title)
                            .font(.body)
                            .foregroundStyle(Color(uiColor: .label))
                            .fixedSize(horizontal: false, vertical: true)

                        if let subtitle = link.subtitle {
                            Text(subtitle)
                                .font(.footnote)
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                    Spacer(minLength: 8)

                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 1)
                .contentShape(.rect)
            }
            .accessibilityAddTraits(.isLink)
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch link.icon {
        case .asset(let name):
            normalizedAssetIcon(name)
        case .github:
            ZStack {
                RoundedRectangle(cornerRadius: 8.4, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08))
                Image(colorScheme == .dark ? "github-mark-white" : "github-mark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 17, height: 17)
            }
            .frame(width: 30, height: 30)
        case .symbol(let name, let tint):
            AppleFeatureBadge(systemImage: name, tint: tint, size: 30)
        }
    }

    @ViewBuilder
    private func normalizedAssetIcon(_ name: String) -> some View {
        let badgeSize: CGFloat = 30
        let cornerRadius: CGFloat = badgeSize * 0.28
        if name == "symbol.twitter.icon" {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(white: colorScheme == .dark ? 0.18 : 0.12))
                Image(name)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 15, height: 15)
                    .foregroundStyle(.white)
            }
            .frame(width: badgeSize, height: badgeSize)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
            }
        } else if name == "Mail" {
            Image(name)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            Image(name)
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

// MARK: - EULA Reader View

private struct AboutAgreementView: View {
    var body: some View {
        ScrollView {
            LicenseTextView(resource: "EULA")
                .lineSpacing(3)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .padding(16)
        }
        .appleGroupedBackground()
        .navigationTitle("End User License Agreement")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Privacy Policy View

private struct TamioPrivacyPolicyView: View {
    private struct CommitmentItem: Identifiable {
        let id: Int
        let icon: String
        let tint: Color
        let title: String
        let text: String
    }

    private var commitments: [CommitmentItem] {
        [
            .init(
                id: 1,
                icon: "key.fill",
                tint: .orange,
                title: String(localized: "Local Keychain storage"),
                text: String(localized: "All SSH passwords, private keys, passphrases, and AI API keys are stored exclusively in your device Keychain and never leave your control.")
            ),
            .init(
                id: 2,
                icon: "network",
                tint: .blue,
                title: String(localized: "Direct server connections"),
                text: String(localized: "SSH, SFTP, and server monitoring traffic goes directly from your device to your servers with no relay or third-party proxy.")
            ),
            .init(
                id: 3,
                icon: "sparkles",
                tint: .purple,
                title: String(localized: "Approval-gated AI & MCP"),
                text: String(localized: "When you use the AI Assistant with a remote provider, only your prompts and approved tool outputs are sent to the provider you configured—never passwords or private keys.")
            ),
            .init(
                id: 4,
                icon: "icloud.fill",
                tint: .teal,
                title: String(localized: "End-to-end encrypted iCloud Sync"),
                text: String(localized: "Optional iCloud Sync encrypts your server inventory end-to-end before storing it in your private Apple iCloud account.")
            ),
            .init(
                id: 5,
                icon: "hand.raised.fill",
                tint: .green,
                title: String(localized: "Zero tracking"),
                text: String(localized: "Tamio collects zero analytics, zero crash tracking, and zero advertising telemetry.")
            ),
        ]
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    AppleFeatureBadge(systemImage: "hand.raised.fill", tint: .blue, size: 56)
                        .accessibilityHidden(true)

                    Text("Privacy Policy")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)

                    Text("Designed for direct, private server operations.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))

            Section {
                ForEach(commitments) { item in
                    HStack(alignment: .top, spacing: 12) {
                        AppleFeatureBadge(systemImage: item.icon, tint: item.tint, size: 30)
                            .padding(.top, 2)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(item.text)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
