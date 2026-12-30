//
//  UpdateCenter.swift
//  Tamio (macOS)
//
//  Native GitHub Releases auto-updater + gentle sidebar notice:
//  - Works on every macOS build (ad-hoc and Developer ID signed, Release and Debug),
//    fetching the latest release from `zxfccmm4/tamio` on GitHub.
//  - Verifies SHA-256 asset digests when provided by GitHub, mounts the DMG,
//    stages `Tamio.app`, strips quarantine attributes, atomically swaps the
//    running app bundle (or installs into `/Applications/Tamio.app` when
//    launched from a read-only volume, App Translocation, or DerivedData),
//    and relaunches.
//

import AppKit
import Combine
import SwiftUI
import TamioDesign
import TamioModule

@MainActor
final class UpdateCenter: ObservableObject {
    static let shared = UpdateCenter()

    static let repository = GitHubReleaseUpdater.defaultRepository

    typealias ReleaseInfo = GitHubReleaseInfo

    enum InstallStage: Equatable, Sendable {
        case verifying
        case extracting

        var title: String {
            switch self {
            case .verifying:
                String(localized: "Verifying checksum…")
            case .extracting:
                String(localized: "Extracting Tamio.app from disk image…")
            }
        }
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, progress: Double, received: Int64, total: Int64, bytesPerSecond: Double)
        case installing(ReleaseInfo, stage: InstallStage)
        case readyToRelaunch(ReleaseInfo, stagedAppURL: URL)
        case relaunching(ReleaseInfo)
        case failed(String)
    }

    private static let autoCheckKey = "sb.moe.tamio.updates.autoCheck"
    private static let autoDownloadKey = "sb.moe.tamio.updates.autoDownload"
    private static let lastCheckKey = "sb.moe.tamio.updates.lastCheck"
    private static let skippedVersionKey = "sb.moe.tamio.updates.skippedVersion"
    private static let etagKey = "sb.moe.tamio.updates.etag"

    /// The version a background check found, shown in the sidebar until dealt with.
    @Published private(set) var available: String?
    @Published private(set) var state: State = .idle
    @Published var isPresentingSheet = false

    @Published var automaticallyChecksForUpdates: Bool {
        didSet { UserDefaults.standard.set(automaticallyChecksForUpdates, forKey: Self.autoCheckKey) }
    }

    @Published var automaticallyDownloadsUpdates: Bool {
        didSet { UserDefaults.standard.set(automaticallyDownloadsUpdates, forKey: Self.autoDownloadKey) }
    }

    @Published private(set) var lastUpdateCheck: Date?

    var skippedVersion: String? {
        get { UserDefaults.standard.string(forKey: Self.skippedVersionKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.skippedVersionKey) }
    }

    var isRelaunching: Bool {
        if case .relaunching = state { return true }
        return false
    }

    /// Works across all macOS builds (Release and Debug, Developer ID and ad-hoc).
    let isSupported = true

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    static var releasesPageURL: URL {
        URL(string: "https://github.com/\(repository)/releases")!
    }

    static var releaseNotesURL: URL {
        URL(string: "https://github.com/\(repository)/releases/tag/v\(currentVersion)")!
    }

    private var scheduledLoopTask: Task<Void, Never>?
    private var activeTask: Task<Void, Never>?
    private var activeDownloader: UpdateDownloadSession?
    private var started = false

    private init() {
        automaticallyChecksForUpdates = UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true
        automaticallyDownloadsUpdates = UserDefaults.standard.object(forKey: Self.autoDownloadKey) as? Bool ?? false
        lastUpdateCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    func start() {
        guard !started else { return }
        started = true

        #if DEBUG
            if let preview = UserDefaults.standard.string(forKey: "TamioPreviewUpdate"), !preview.isEmpty {
                available = preview
            }
            if let previewState = ProcessInfo.processInfo.environment["TAMIO_PREVIEW_UPDATE_STATE"], !previewState.isEmpty {
                applyDebugPreviewState(previewState)
                return
            }
        #endif

        // Keep Sparkle disabled unless explicitly testing a Sparkle feed, so its
        // unconfigured ed25519 signature check never blocks ad-hoc GitHub builds.
        if Self.debugFeed != nil {
            Mac.startUpdater()
        }

        scheduledLoopTask?.cancel()
        scheduledLoopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                guard let self else { return }
                if automaticallyChecksForUpdates {
                    let stale = lastUpdateCheck.map { Date().timeIntervalSince($0) >= 6 * 3600 } ?? true
                    if stale {
                        await performCheck(userInitiated: false)
                    }
                }
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    #if DEBUG
        private func applyDebugPreviewState(_ mode: String) {
            let sample = ReleaseInfo(
                version: "0.6.0",
                tagName: "v0.6.0-b46",
                title: "Tamio v0.6.0-b46",
                notes: """
                ### Changes
                - fix(monitor): tighten fleet polling edge cases and credit @dong4j
                - perf(macOS): reduce CPU usage with large SSH fleets (#1)
                - feat(update): redesign native Software Update sheet and ensure reliable restart

                ---
                ### Downloads
                - **iOS / iPadOS**: `TamioMobile-v0.6.0-b46.ipa` (unsigned sideloadable IPA for AltStore, SideStore, Sideloadly, Feather, or TrollStore)
                - **macOS**: `Tamio-v0.6.0-b46-macOS.dmg` (ad-hoc signed DMG; right-click → Open on first launch if Gatekeeper prompts)
                """,
                htmlURL: URL(string: "https://github.com/\(Self.repository)/releases/tag/v0.6.0-b46")!,
                downloadURL: URL(string: "https://github.com/\(Self.repository)/releases/download/v0.6.0-b46/Tamio-v0.6.0-b46-macOS.dmg")!,
                assetName: "Tamio-v0.6.0-b46-macOS.dmg",
                assetSize: 54_500_000,
                sha256: "8f3c2a9b4d71e60a1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f3a4b",
                publishedAt: Date().addingTimeInterval(-9 * 60)
            )
            let stagedPath = ProcessInfo.processInfo.environment["TAMIO_PREVIEW_UPDATE_STAGED_APP"]
                ?? Self.updatesCacheDirectory().appendingPathComponent("staged/Tamio.app").path
            let stagedURL = URL(fileURLWithPath: stagedPath)

            switch mode.lowercased() {
            case "checking":
                state = .checking
            case "uptodate":
                lastUpdateCheck = Date()
                state = .upToDate
            case "available":
                available = sample.version
                state = .available(sample)
            case "downloading":
                available = sample.version
                state = .downloading(sample, progress: 0.78, received: 42_510_000, total: 54_500_000, bytesPerSecond: 14_800_000)
            case "verifying":
                available = sample.version
                state = .installing(sample, stage: .verifying)
            case "extracting":
                available = sample.version
                state = .installing(sample, stage: .extracting)
            case "ready":
                available = sample.version
                state = .readyToRelaunch(sample, stagedAppURL: stagedURL)
            case "relaunching":
                available = sample.version
                state = .relaunching(sample)
            case "failed":
                state = .failed("Could not verify SHA-256 digest for Tamio-v0.6.0-b46-macOS.dmg. Check your connection and try again.")
            default:
                available = sample.version
                state = .available(sample)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.isPresentingSheet = true
            }
        }
    #endif

    static var debugFeed: String? {
        #if DEBUG
            ProcessInfo.processInfo.environment["TAMIO_UPDATE_FEED"]
        #else
            nil
        #endif
    }

    func checkNow(force: Bool = false) {
        if !force {
            if case let .readyToRelaunch(release, stagedAppURL) = state {
                if Self.isValidAppBundle(at: stagedAppURL) {
                    isPresentingSheet = true
                    return
                }
                state = .available(release)
                isPresentingSheet = true
                return
            }
            if case .downloading = state {
                isPresentingSheet = true
                return
            }
            if case .installing = state {
                isPresentingSheet = true
                return
            }
            if case .relaunching = state {
                isPresentingSheet = true
                return
            }
            if case .available = state {
                isPresentingSheet = true
                return
            }
        }
        isPresentingSheet = true
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.performCheck(userInitiated: true)
        }
    }

    func downloadAndInstall(_ release: ReleaseInfo) {
        guard !isRelaunching else { return }
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.performDownloadAndStage(release)
        }
    }

    func cancelActiveOperation() {
        guard !isRelaunching else { return }
        activeDownloader?.cancel()
        activeDownloader = nil
        activeTask?.cancel()
        activeTask = nil
        if case let .downloading(release, _, _, _, _) = state {
            state = .available(release)
        } else if case let .installing(release, _) = state {
            state = .available(release)
        } else if case .checking = state {
            state = .idle
        }
    }

    func skipVersion(_ version: String) {
        guard !isRelaunching else { return }
        skippedVersion = version
        if available == version {
            available = nil
        }
        state = .idle
        isPresentingSheet = false
    }

    func installDestinationURL() -> URL {
        #if DEBUG
            if let override = ProcessInfo.processInfo.environment["TAMIO_UPDATE_INSTALL_TARGET"], !override.isEmpty {
                return URL(fileURLWithPath: override).standardizedFileURL
            }
        #endif
        let currentURL = Bundle.main.bundleURL.standardizedFileURL
        let path = currentURL.path
        let isDevOrReadOnly = path.hasPrefix("/Volumes/")
            || path.contains("/AppTranslocation/")
            || path.contains("/DerivedData/")
            || path.contains("/Xcode/")
        if !isDevOrReadOnly, path.hasSuffix(".app"),
           FileManager.default.isWritableFile(atPath: currentURL.deletingLastPathComponent().path)
        {
            return currentURL
        }
        return URL(fileURLWithPath: "/Applications/Tamio.app")
    }

    func installAndRelaunch(_ release: ReleaseInfo, stagedAppURL: URL) {
        guard !isRelaunching else { return }
        guard Self.isValidAppBundle(at: stagedAppURL) else {
            state = .failed(String(localized: "The staged update could not be found on disk. Please download the update again."))
            return
        }

        let targetURL = installDestinationURL()
        state = .relaunching(release)

        do {
            try Self.launchSwapAndRelaunchScript(stagedAppURL: stagedAppURL, targetAppURL: targetURL)
            AppDelegate.shared?.prepareForUpdaterRestart()
            // Close the modal sheet before asking AppKit to terminate; calling
            // `NSApp.terminate(nil)` while a sheet is attached is silently ignored.
            isPresentingSheet = false
            Mac.terminate(forceFallback: true)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Semver Comparison

    nonisolated static func normalizedVersion(_ raw: String) -> String {
        GitHubReleaseUpdater.normalizedVersion(raw)
    }

    nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        GitHubReleaseUpdater.compareVersions(lhs, rhs)
    }

    // MARK: - Check Implementation

    private func performCheck(userInitiated: Bool) async {
        if userInitiated {
            state = .checking
        }

        let apiURL: URL = {
            #if DEBUG
                if let custom = ProcessInfo.processInfo.environment["TAMIO_UPDATE_API_URL"],
                   let url = URL(string: custom)
                {
                    return url
                }
            #endif
            return URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
        }()

        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tamio/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        if !userInitiated, let etag = UserDefaults.standard.string(forKey: Self.etagKey), !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                if userInitiated { state = .failed(String(localized: "Invalid response from GitHub.")) }
                return
            }

            let now = Date()
            lastUpdateCheck = now
            UserDefaults.standard.set(now, forKey: Self.lastCheckKey)

            if http.statusCode == 304 {
                if userInitiated { state = .upToDate }
                return
            }

            guard (200 ..< 300).contains(http.statusCode) else {
                if userInitiated {
                    let message = Self.parseGitHubError(data: data) ?? "HTTP \(http.statusCode)"
                    state = .failed(String(localized: "Could not check for updates: \(message)"))
                }
                return
            }

            if let etag = http.value(forHTTPHeaderField: "ETag") {
                UserDefaults.standard.set(etag, forKey: Self.etagKey)
            }

            guard let release = Self.parseGitHubRelease(data: data) else {
                if userInitiated {
                    state = .failed(String(localized: "No macOS disk image was found in the latest GitHub release."))
                }
                return
            }

            let isNewer = Self.compareVersions(release.version, Self.currentVersion) == .orderedDescending
            guard isNewer else {
                available = nil
                if userInitiated {
                    state = .upToDate
                } else {
                    state = .idle
                }
                return
            }

            if !userInitiated, skippedVersion == release.version {
                return
            }

            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                available = release.version
            }
            state = .available(release)

            if !userInitiated, automaticallyDownloadsUpdates {
                await performDownloadAndStage(release)
            }
        } catch is CancellationError {
            if userInitiated { state = .idle }
        } catch {
            if userInitiated {
                state = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Download, Verify & Stage

    private func performDownloadAndStage(_ release: ReleaseInfo) async {
        let updatesDir = Self.updatesCacheDirectory()
        let dmgURL = updatesDir.appendingPathComponent(release.assetName)
        let stagedAppURL = updatesDir.appendingPathComponent("staged/Tamio.app")

        state = .downloading(release, progress: 0, received: 0, total: release.assetSize, bytesPerSecond: 0)

        do {
            try FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
            let downloader = UpdateDownloadSession(tempFileExtension: "dmg", errorDomain: "UpdateCenter")
            activeDownloader = downloader
            let downloadedTempURL = try await downloader.download(from: release.downloadURL) { [weak self] received, total, speed in
                Task { @MainActor [weak self] in
                    guard let self, case .downloading = state else { return }
                    let expected = total > 0 ? total : release.assetSize
                    let progress = expected > 0 ? min(1.0, Double(received) / Double(expected)) : 0
                    state = .downloading(
                        release,
                        progress: progress,
                        received: received,
                        total: expected,
                        bytesPerSecond: speed
                    )
                }
            }
            activeDownloader = nil

            try? FileManager.default.removeItem(at: dmgURL)
            try FileManager.default.moveItem(at: downloadedTempURL, to: dmgURL)

            if let expectedSHA = release.sha256 {
                state = .installing(release, stage: .verifying)
                let actualSHA = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256Hex(of: dmgURL)
                }.value
                guard actualSHA.caseInsensitiveCompare(expectedSHA) == .orderedSame else {
                    try? FileManager.default.removeItem(at: dmgURL)
                    state = .failed(String(localized: "Downloaded update failed SHA-256 verification."))
                    return
                }
            }

            state = .installing(release, stage: .extracting)
            try await Task.detached(priority: .userInitiated) {
                try Self.extractAppFromDMG(dmgURL: dmgURL, stagedAppURL: stagedAppURL)
            }.value

            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                available = release.version
            }
            state = .readyToRelaunch(release, stagedAppURL: stagedAppURL)
        } catch is CancellationError {
            state = .available(release)
        } catch {
            activeDownloader = nil
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - GitHub JSON & Disk Helpers

    private nonisolated static func isValidAppBundle(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return false }
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        return FileManager.default.fileExists(atPath: plistURL.path)
    }

    private nonisolated static func parseGitHubError(data: Data) -> String? {
        GitHubReleaseUpdater.parseError(data: data)
    }

    private nonisolated static func parseGitHubRelease(data: Data) -> ReleaseInfo? {
        GitHubReleaseUpdater.parseRelease(data: data, assetExtension: ".dmg", preferredNameKeywords: ["macos"])
    }

    private nonisolated static func updatesCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let bundleID = Bundle.main.bundleIdentifier ?? "sb.moe.tamio"
        return caches.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("Updates", isDirectory: true)
    }

    private nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        try GitHubReleaseUpdater.sha256Hex(of: fileURL)
    }

    private nonisolated static func extractAppFromDMG(dmgURL: URL, stagedAppURL: URL) throws {
        let attachResult = try runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-plist"]
        )
        guard attachResult.status == 0,
              let plist = try? PropertyListSerialization.propertyList(from: attachResult.stdout, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first
        else {
            throw NSError(domain: "UpdateCenter", code: 1, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Could not mount the downloaded disk image."),
            ])
        }

        defer {
            _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountPath, "-force"])
        }

        let mountURL = URL(fileURLWithPath: mountPath, isDirectory: true)
        let sourceAppURL = mountURL.appendingPathComponent("Tamio.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: sourceAppURL.path) else {
            throw NSError(domain: "UpdateCenter", code: 2, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Tamio.app was not found inside the downloaded disk image."),
            ])
        }

        let infoPlistURL = sourceAppURL.appendingPathComponent("Contents/Info.plist")
        if let infoData = try? Data(contentsOf: infoPlistURL),
           let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
           let bundleID = info["CFBundleIdentifier"] as? String
        {
            guard bundleID == "sb.moe.tamio" || bundleID == "sb.moe.tamio.debug" else {
                throw NSError(domain: "UpdateCenter", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: String(localized: "Unexpected bundle identifier in update: \(bundleID)"),
                ])
            }
        }

        let stagingRoot = stagedAppURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: stagedAppURL)

        let copyResult = try runProcess("/usr/bin/ditto", arguments: [sourceAppURL.path, stagedAppURL.path])
        guard copyResult.status == 0 else {
            throw NSError(domain: "UpdateCenter", code: 4, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Failed to stage Tamio.app for installation."),
            ])
        }

        // Remove quarantine on staged bundle so ad-hoc signed GitHub builds launch cleanly.
        _ = try? runProcess("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path])
    }

    private nonisolated static func launchSwapAndRelaunchScript(stagedAppURL: URL, targetAppURL: URL) throws {
        let updatesDir = updatesCacheDirectory()
        try FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
        let scriptURL = updatesDir.appendingPathComponent("apply-update.sh")
        let logURL = updatesDir.deletingLastPathComponent().appendingPathComponent("update-apply.log")
        let pid = ProcessInfo.processInfo.processIdentifier

        let script = """
        #!/bin/sh
        set -eu

        OLD_PID="$1"
        STAGED="$2"
        TARGET="$3"
        STAGING_ROOT="$4"

        log() {
          printf '[%s] %s\\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"
        }

        log "Updater started (pid=$$, waiting for old pid=$OLD_PID)"
        log "Staged: $STAGED"
        log "Target: $TARGET"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 75 ]; then
            log "Old process $OLD_PID still alive after 15s; sending SIGTERM"
            kill -TERM "$OLD_PID" 2>/dev/null || true
            break
          fi
          sleep 0.2
        done

        j=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
          j=$((j + 1))
          if [ "$j" -ge 15 ]; then
            log "Old process $OLD_PID did not exit; aborting swap"
            exit 1
          fi
          sleep 0.2
        done

        # Brief pause so LaunchServices clears the exited process before relaunch.
        sleep 0.3

        if [ ! -d "$STAGED" ]; then
          log "Staged app missing at $STAGED"
          exit 1
        fi

        TARGET_DIR="$(dirname "$TARGET")"
        BACKUP="${TARGET}.previous"

        swap_unprivileged() {
          mkdir -p "$TARGET_DIR" || return 1
          rm -rf "$BACKUP" || return 1
          if [ -e "$TARGET" ]; then
            mv "$TARGET" "$BACKUP" || return 1
          fi
          if mv "$STAGED" "$TARGET" 2>/dev/null || { /usr/bin/ditto "$STAGED" "$TARGET" && rm -rf "$STAGED"; }; then
            rm -rf "$BACKUP" 2>/dev/null || true
            return 0
          fi
          if [ -e "$BACKUP" ] && [ ! -e "$TARGET" ]; then
            mv "$BACKUP" "$TARGET" 2>/dev/null || true
          fi
          return 1
        }

        if swap_unprivileged; then
          log "Swapped app bundle directly"
        else
          log "Direct swap failed; requesting administrator privileges"
          SWAP_HELPER="${STAGING_ROOT}/privileged-swap.sh"
          cat > "$SWAP_HELPER" << 'SWAPEOF'
        #!/bin/sh
        set -eu
        STAGED="$1"
        TARGET="$2"
        BACKUP="${TARGET}.previous"
        mkdir -p "$(dirname "$TARGET")"
        rm -rf "$BACKUP"
        if [ -e "$TARGET" ]; then
          mv "$TARGET" "$BACKUP"
        fi
        if mv "$STAGED" "$TARGET" 2>/dev/null || { /usr/bin/ditto "$STAGED" "$TARGET" && rm -rf "$STAGED"; }; then
          rm -rf "$BACKUP" 2>/dev/null || true
        else
          if [ -e "$BACKUP" ] && [ ! -e "$TARGET" ]; then
            mv "$BACKUP" "$TARGET" 2>/dev/null || true
          fi
          exit 1
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
        SWAPEOF
          chmod 700 "$SWAP_HELPER"
          if /usr/bin/osascript - "$SWAP_HELPER" "$STAGED" "$TARGET" << 'ASEOF'
        on run argv
          set helperPath to quoted form of (item 1 of argv)
          set stagedPath to quoted form of (item 2 of argv)
          set targetPath to quoted form of (item 3 of argv)
          do shell script helperPath & " " & stagedPath & " " & targetPath with administrator privileges
        end run
        ASEOF
          then
            log "Swapped app bundle with administrator privileges"
          else
            log "Privileged swap failed; restoring previous app if available"
            if [ -e "$BACKUP" ] && [ ! -e "$TARGET" ]; then
              mv "$BACKUP" "$TARGET" 2>/dev/null || true
            fi
            if [ -d "$TARGET" ]; then
              /usr/bin/open -n "$TARGET" 2>/dev/null || true
            fi
            exit 1
          fi
        fi

        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
        /usr/bin/touch "$TARGET" 2>/dev/null || true
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" 2>/dev/null || true

        log "Relaunching $TARGET"
        launched=0
        for attempt in 1 2 3; do
          if /usr/bin/open -n "$TARGET"; then
            launched=1
            break
          fi
          log "open -n attempt $attempt failed; retrying"
          sleep 0.5
        done
        if [ "$launched" -eq 0 ]; then
          log "open -n failed; falling back to plain open"
          /usr/bin/open "$TARGET" || true
        fi

        log "Cleaning up staging directory $STAGING_ROOT"
        rm -rf "$STAGING_ROOT"
        log "Update completed"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        // Launch detached via nohup in a background subshell so the updater
        // script is reparented to launchd and survives the app's exit cleanly.
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [
            "-c",
            "nohup /bin/sh \"$1\" \"$2\" \"$3\" \"$4\" \"$5\" </dev/null >\"$6\" 2>&1 &",
            "_",
            scriptURL.path,
            String(pid),
            stagedAppURL.path,
            targetAppURL.path,
            updatesDir.path,
            logURL.path,
        ]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
        launcher.waitUntilExit()
        guard launcher.terminationStatus == 0 else {
            throw NSError(domain: "UpdateCenter", code: 5, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Could not launch the update installer helper."),
            ])
        }
    }

    private nonisolated static func runProcess(_ path: String, arguments: [String]) throws -> (status: Int32, stdout: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, data)
    }
}

// MARK: - Pure AppKit Software Update Sheet

struct MacUpdateSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MacUpdateSheetBridge(onClose: { dismiss() })
            .frame(width: 540)
            .interactiveDismissDisabled(UpdateCenter.shared.isRelaunching)
    }
}

private struct MacUpdateSheetBridge: NSViewControllerRepresentable {
    let onClose: () -> Void

    func makeNSViewController(context _: Context) -> MacUpdateSheetViewController {
        MacUpdateSheetViewController(onClose: onClose)
    }

    func updateNSViewController(_: MacUpdateSheetViewController, context _: Context) {}
}

@MainActor
final class MacUpdateSheetViewController: NSViewController {
    private let center = UpdateCenter.shared
    private let onClose: () -> Void
    private var cancellable: AnyCancellable?

    private let contentStack = NSStackView()
    private let footerStack = NSStackView()
    private var lastStateKey = ""
    private var activeProgressBar: NSProgressIndicator?
    private var activePctLabel: NSTextField?
    private var activeBytesLabel: NSTextField?
    private var activeSpeedLabel: NSTextField?
    private var activeBadgeLabel: NSTextField?
    private weak var rootHairline: NSView?

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = UpdateAppearanceView(frame: NSRect(x: 0, y: 0, width: 540, height: 280))
        root.wantsLayer = true
        root.onAppearanceChange = { [weak self] in
            guard let self else { return }
            self.view.effectiveAppearance.performAsCurrentDrawingAppearance {
                self.rootHairline?.layer?.backgroundColor = RXNativeColor.hairline.cgColor
            }
            self.render(force: true)
        }
        view = root

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        let hair = NSView()
        hair.wantsLayer = true
        root.effectiveAppearance.performAsCurrentDrawingAppearance {
            hair.layer?.backgroundColor = RXNativeColor.hairline.cgColor
        }
        hair.translatesAutoresizingMaskIntoConstraints = false
        hair.heightAnchor.constraint(equalToConstant: 1).isActive = true
        rootHairline = hair

        footerStack.orientation = .horizontal
        footerStack.alignment = .centerY
        footerStack.spacing = RX.Space.s2
        footerStack.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(contentStack)
        root.addSubview(hair)
        root.addSubview(footerStack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 540),
            contentStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: root.topAnchor),
            hair.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            hair.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            hair.topAnchor.constraint(equalTo: contentStack.bottomAnchor),
            footerStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            footerStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            footerStack.topAnchor.constraint(equalTo: hair.bottomAnchor, constant: 14),
            footerStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])

        render(force: true)
        cancellable = center.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.render(force: false)
            }
    }

    private var stateKey: String {
        switch center.state {
        case .idle, .checking: "checking"
        case .upToDate: "upToDate"
        case let .available(r): "available-\(r.tagName)"
        case let .downloading(r, _, _, _, _): "downloading-\(r.tagName)"
        case let .installing(r, stage): "installing-\(r.tagName)-\(stage)"
        case let .readyToRelaunch(r, _): "ready-\(r.tagName)"
        case let .relaunching(r): "relaunching-\(r.tagName)"
        case .failed: "failed"
        }
    }

    private func render(force: Bool) {
        let key = stateKey
        // Fast path for download progress ticks: mutate bar & labels in place.
        if !force, key == lastStateKey, case let .downloading(_, progress, received, total, speed) = center.state {
            let pct = Int((progress * 100).rounded())
            activeProgressBar?.doubleValue = max(0, min(1, progress))
            activePctLabel?.stringValue = "\(pct)%"
            activeBadgeLabel?.stringValue = "\(pct)%"
            activeBytesLabel?.stringValue = "\(RXFormat.bytesString(Double(received))) / \(RXFormat.bytesString(Double(total)))"
            activeSpeedLabel?.stringValue = speed > 0 ? RXFormat.rateString(speed) : ""
            return
        }
        lastStateKey = key
        activeProgressBar = nil
        activePctLabel = nil
        activeBytesLabel = nil
        activeSpeedLabel = nil
        activeBadgeLabel = nil

        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        footerStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            renderContents()
        }
    }

    private func renderContents() {

        switch center.state {
        case .idle, .checking:
            addCenteredStatus(
                spinner: true,
                symbol: nil,
                tint: RXNativeColor.accent,
                title: String(localized: "Checking for Updates…"),
                subtitle: String(localized: "Looking for the latest Tamio release on GitHub."),
                metaPill: String(localized: "Current version \(UpdateCenter.currentVersion)")
            )
            addFooterLabel(UpdateCenter.repository, tertiary: true)
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Cancel"), action: #selector(onCancelAndClose)))

        case .upToDate:
            let pill: String = {
                if let last = center.lastUpdateCheck {
                    return String(localized: "Version \(UpdateCenter.currentVersion) · Checked \(RXFormat.relative(last))")
                }
                return String(localized: "Version \(UpdateCenter.currentVersion)")
            }()
            addCenteredStatus(
                spinner: false,
                symbol: "checkmark",
                tint: RXNativeColor.success,
                title: String(localized: "Tamio Is Up to Date"),
                subtitle: String(localized: "Tamio \(UpdateCenter.currentVersion) is the latest available release."),
                metaPill: pill
            )
            footerStack.addArrangedSubview(makeLinkBtn(String(localized: "View Releases on GitHub"), url: UpdateCenter.releasesPageURL))
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Check Again"), action: #selector(onCheckAgain)))
            footerStack.addArrangedSubview(makeBtn(String(localized: "Done"), primary: true, isDefault: true, action: #selector(onCloseTapped)))

        case let .available(release):
            addReleaseSection(release, badgeText: String(localized: "New Update"), symbol: "sparkles", tint: RXNativeColor.accent, statusView: nil)
            footerStack.addArrangedSubview(makePlainBtn(String(localized: "Skip This Version"), action: #selector(onSkip)))
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Later"), action: #selector(onCloseTapped)))
            footerStack.addArrangedSubview(makeBtn(String(localized: "Download & Install"), primary: true, isDefault: true, action: #selector(onDownloadInstall)))

        case let .downloading(release, progress, received, total, speed):
            let pct = Int((progress * 100).rounded())
            let bar = NSProgressIndicator()
            bar.isIndeterminate = false
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = max(0, min(1, progress))
            bar.style = .bar
            activeProgressBar = bar

            let nameLbl = NSTextField(wrappingLabelWithString: String(localized: "Downloading \(release.assetName)"))
            nameLbl.font = .systemFont(ofSize: 12.5, weight: .medium)
            nameLbl.textColor = RXNativeColor.ink

            let pctLbl = NSTextField(labelWithString: "\(pct)%")
            pctLbl.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
            pctLbl.textColor = RXNativeColor.accent
            activePctLabel = pctLbl

            let top = NSStackView(views: [nameLbl, NSView(), pctLbl])
            top.orientation = .horizontal
            top.alignment = .firstBaseline

            let bytesLbl = NSTextField(labelWithString: "\(RXFormat.bytesString(Double(received))) / \(RXFormat.bytesString(Double(total)))")
            bytesLbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            bytesLbl.textColor = RXNativeColor.inkSecondary
            activeBytesLabel = bytesLbl

            let spdLbl = NSTextField(labelWithString: speed > 0 ? RXFormat.rateString(speed) : "")
            spdLbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            spdLbl.textColor = RXNativeColor.inkTertiary
            activeSpeedLabel = spdLbl

            let bottom = NSStackView(views: [bytesLbl, NSView(), spdLbl])
            bottom.orientation = .horizontal

            let box = makeStatusCard(tint: RXNativeColor.accent, activeStep: 0, ready: false, inner: [top, bar, bottom])
            addReleaseSection(release, badgeText: "\(pct)%", symbol: "arrow.down", tint: RXNativeColor.accent, statusView: box)
            footerStack.addArrangedSubview(makeBtn(String(localized: "Cancel"), action: #selector(onCancelOp)))
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Continue in Background"), action: #selector(onCloseTapped)))

        case let .installing(release, stage):
            let spin = NSProgressIndicator()
            spin.style = .spinning
            spin.controlSize = .small
            spin.startAnimation(nil)
            let lbl = NSTextField(wrappingLabelWithString: stage.title)
            lbl.font = .systemFont(ofSize: 12.5, weight: .medium)
            lbl.textColor = RXNativeColor.ink
            let row = NSStackView(views: [spin, lbl, NSView()])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8

            let bar = NSProgressIndicator()
            bar.isIndeterminate = true
            bar.style = .bar
            bar.startAnimation(nil)

            let badge = stage == .verifying ? String(localized: "Verifying") : String(localized: "Extracting")
            let sym = stage == .verifying ? "checkmark.shield" : "shippingbox"
            let box = makeStatusCard(tint: RXNativeColor.accent, activeStep: 1, ready: false, inner: [row, bar])
            addReleaseSection(release, badgeText: badge, symbol: sym, tint: RXNativeColor.accent, statusView: box)
            footerStack.addArrangedSubview(makeBtn(String(localized: "Cancel"), action: #selector(onCancelOp)))
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Continue in Background"), action: #selector(onCloseTapped)))

        case let .readyToRelaunch(release, _):
            let icon = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)!)
            icon.contentTintColor = RXNativeColor.success
            let t = NSTextField(labelWithString: String(localized: "Ready to Install & Relaunch"))
            t.font = .systemFont(ofSize: 13, weight: .semibold)
            t.textColor = RXNativeColor.ink
            let d = NSTextField(wrappingLabelWithString: String(localized: "Tamio will update \(center.installDestinationURL().path) and reopen automatically."))
            d.font = RXNativeFont.help
            d.textColor = RXNativeColor.inkSecondary
            d.isSelectable = true
            let col = NSStackView(views: [t, d])
            col.orientation = .vertical
            col.alignment = .leading
            col.spacing = 3
            let row = NSStackView(views: [icon, col])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 10
            let box = makeStatusCard(tint: RXNativeColor.success, activeStep: 2, ready: true, inner: [row])
            addReleaseSection(release, badgeText: String(localized: "Ready"), symbol: "checkmark.circle.fill", tint: RXNativeColor.success, statusView: box)
            footerStack.addArrangedSubview(makeBtn(String(localized: "Later"), action: #selector(onCloseTapped)))
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Install & Relaunch"), primary: true, isDefault: true, action: #selector(onRelaunch)))

        case let .relaunching(release):
            let spin = NSProgressIndicator()
            spin.style = .spinning
            spin.controlSize = .small
            spin.startAnimation(nil)
            let t = NSTextField(labelWithString: String(localized: "Restarting Tamio…"))
            t.font = .systemFont(ofSize: 13, weight: .semibold)
            t.textColor = RXNativeColor.ink
            let d = NSTextField(wrappingLabelWithString: String(localized: "Applying the update and reopening automatically."))
            d.font = RXNativeFont.help
            d.textColor = RXNativeColor.inkSecondary
            let col = NSStackView(views: [t, d])
            col.orientation = .vertical
            col.alignment = .leading
            col.spacing = 2
            let row = NSStackView(views: [spin, col])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            let box = makeStatusCard(tint: RXNativeColor.accent, activeStep: 2, ready: false, inner: [row])
            addReleaseSection(release, badgeText: String(localized: "Restarting"), symbol: "arrow.triangle.2.circlepath", tint: RXNativeColor.accent, statusView: box)
            addFooterLabel(String(localized: "Closing Tamio to finish installation…"), tertiary: false)
            footerStack.addArrangedSubview(NSView())

        case let .failed(message):
            let wrap = NSStackView()
            wrap.orientation = .vertical
            wrap.alignment = .centerX
            wrap.spacing = 14
            wrap.edgeInsets = NSEdgeInsets(top: 28, left: 28, bottom: 28, right: 28)
            wrap.addArrangedSubview(makeHeroIcon(spinner: false, symbol: "exclamationmark", tint: RXNativeColor.warning))
            let t = NSTextField(labelWithString: String(localized: "Update Failed"))
            t.font = .systemFont(ofSize: 18, weight: .bold)
            t.textColor = RXNativeColor.ink
            let d = NSTextField(labelWithString: String(localized: "Tamio could not complete the software update."))
            d.font = RXNativeFont.body
            d.textColor = RXNativeColor.inkSecondary
            let msgBox = NSView()
            msgBox.wantsLayer = true
            msgBox.layer?.cornerRadius = RX.Radius.lg
            msgBox.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            msgBox.layer?.borderWidth = 0.75
            msgBox.layer?.borderColor = RXNativeColor.hairline.cgColor
            let msg = NSTextField(wrappingLabelWithString: message)
            msg.font = .systemFont(ofSize: 12)
            msg.textColor = RXNativeColor.inkSecondary
            msg.isSelectable = true
            msg.translatesAutoresizingMaskIntoConstraints = false
            msgBox.addSubview(msg)
            NSLayoutConstraint.activate([
                msg.leadingAnchor.constraint(equalTo: msgBox.leadingAnchor, constant: 12),
                msg.trailingAnchor.constraint(equalTo: msgBox.trailingAnchor, constant: -12),
                msg.topAnchor.constraint(equalTo: msgBox.topAnchor, constant: 10),
                msg.bottomAnchor.constraint(equalTo: msgBox.bottomAnchor, constant: -10),
            ])
            wrap.addArrangedSubview(t)
            wrap.addArrangedSubview(d)
            wrap.addArrangedSubview(msgBox)
            msgBox.widthAnchor.constraint(equalTo: wrap.widthAnchor, constant: -56).isActive = true
            contentStack.addArrangedSubview(wrap)
            wrap.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

            footerStack.addArrangedSubview(makeLinkBtn(String(localized: "Open Releases Page"), url: UpdateCenter.releasesPageURL))
            footerStack.addArrangedSubview(NSView())
            footerStack.addArrangedSubview(makeBtn(String(localized: "Close"), action: #selector(onCloseTapped)))
            footerStack.addArrangedSubview(makeBtn(String(localized: "Retry"), primary: true, isDefault: true, action: #selector(onCheckAgain)))
        }
    }

    private func addCenteredStatus(spinner: Bool, symbol: String?, tint: NSColor, title: String, subtitle: String, metaPill: String) {
        let wrap = NSStackView()
        wrap.orientation = .vertical
        wrap.alignment = .centerX
        wrap.spacing = 12
        wrap.edgeInsets = NSEdgeInsets(top: 34, left: 32, bottom: 34, right: 32)
        wrap.addArrangedSubview(makeHeroIcon(spinner: spinner, symbol: symbol, tint: tint))

        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 18, weight: .bold)
        t.textColor = RXNativeColor.ink
        t.alignment = .center

        let s = NSTextField(wrappingLabelWithString: subtitle)
        s.font = RXNativeFont.body
        s.textColor = RXNativeColor.inkSecondary
        s.alignment = .center
        s.preferredMaxLayoutWidth = 380

        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 11
        pill.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
        pill.layer?.borderWidth = 0.75
        pill.layer?.borderColor = RXNativeColor.hairline.cgColor
        let pl = NSTextField(labelWithString: metaPill)
        pl.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        pl.textColor = RXNativeColor.inkSecondary
        pl.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(pl)
        NSLayoutConstraint.activate([
            pl.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 12),
            pl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
            pl.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
            pl.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
        ])

        wrap.addArrangedSubview(t)
        wrap.addArrangedSubview(s)
        wrap.addArrangedSubview(pill)
        contentStack.addArrangedSubview(wrap)
        wrap.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func makeHeroIcon(spinner: Bool, symbol: String?, tint: NSColor) -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([holder.widthAnchor.constraint(equalToConstant: 80), holder.heightAnchor.constraint(equalToConstant: 74)])

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 66),
            icon.heightAnchor.constraint(equalToConstant: 66),
            icon.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        ])

        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 12
        badge.layer?.borderWidth = 2
        badge.layer?.borderColor = RXNativeColor.surface.cgColor
        badge.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 24),
            badge.heightAnchor.constraint(equalToConstant: 24),
            badge.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -2),
            badge.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -2),
        ])
        if spinner {
            badge.layer?.backgroundColor = RXNativeColor.surface.cgColor
            let ind = NSProgressIndicator()
            ind.style = .spinning
            ind.controlSize = .small
            ind.startAnimation(nil)
            ind.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(ind)
            NSLayoutConstraint.activate([ind.centerXAnchor.constraint(equalTo: badge.centerXAnchor), ind.centerYAnchor.constraint(equalTo: badge.centerYAnchor)])
        } else if let symbol {
            badge.layer?.backgroundColor = tint.cgColor
            let sym = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 11, weight: .bold))!)
            sym.contentTintColor = .white
            sym.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(sym)
            NSLayoutConstraint.activate([sym.centerXAnchor.constraint(equalTo: badge.centerXAnchor), sym.centerYAnchor.constraint(equalTo: badge.centerYAnchor)])
        }
        return holder
    }

    private func addReleaseSection(_ release: UpdateCenter.ReleaseInfo, badgeText: String, symbol: String, tint: NSColor, statusView: NSView?) {
        let wrap = NSStackView()
        wrap.orientation = .vertical
        wrap.alignment = .leading
        wrap.spacing = 14
        wrap.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 18, right: 24)

        // Header
        let appIcon = NSImageView(image: NSApp.applicationIconImage)
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([appIcon.widthAnchor.constraint(equalToConstant: 52), appIcon.heightAnchor.constraint(equalToConstant: 52)])

        let titleLbl = NSTextField(wrappingLabelWithString: release.title)
        titleLbl.font = .systemFont(ofSize: 18, weight: .bold)
        titleLbl.textColor = RXNativeColor.ink

        let badgePill = NSView()
        badgePill.wantsLayer = true
        badgePill.layer?.cornerRadius = 11
        badgePill.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
        badgePill.layer?.borderWidth = 0.5
        badgePill.layer?.borderColor = tint.withAlphaComponent(0.28).cgColor
        let bIcon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))!)
        bIcon.contentTintColor = tint
        let bLbl = NSTextField(labelWithString: badgeText)
        bLbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        bLbl.textColor = tint
        activeBadgeLabel = bLbl
        let bRow = NSStackView(views: [bIcon, bLbl])
        bRow.orientation = .horizontal
        bRow.alignment = .centerY
        bRow.spacing = 4
        bRow.translatesAutoresizingMaskIntoConstraints = false
        badgePill.addSubview(bRow)
        NSLayoutConstraint.activate([
            bRow.leadingAnchor.constraint(equalTo: badgePill.leadingAnchor, constant: 9),
            bRow.trailingAnchor.constraint(equalTo: badgePill.trailingAnchor, constant: -9),
            bRow.topAnchor.constraint(equalTo: badgePill.topAnchor, constant: 3.5),
            bRow.bottomAnchor.constraint(equalTo: badgePill.bottomAnchor, constant: -3.5),
        ])

        let topTitle = NSStackView(views: [titleLbl, NSView(), badgePill])
        topTitle.orientation = .horizontal
        topTitle.alignment = .centerY

        let targetLabel = release.version == UpdateCenter.currentVersion ? release.tagName : "v\(release.version)"
        let verPill = NSTextField(labelWithString: " v\(UpdateCenter.currentVersion) → \(targetLabel) ")
        verPill.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        verPill.textColor = RXNativeColor.accent
        verPill.wantsLayer = true
        verPill.layer?.cornerRadius = 9
        verPill.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.12).cgColor

        var metaViews: [NSView] = [verPill]
        if release.assetSize > 0 {
            let m = NSTextField(labelWithString: RXFormat.bytesString(Double(release.assetSize)))
            m.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            m.textColor = RXNativeColor.inkSecondary
            metaViews.append(m)
        }
        if let date = release.publishedAt {
            let m = NSTextField(labelWithString: RXFormat.relative(date))
            m.font = .systemFont(ofSize: 11.5)
            m.textColor = RXNativeColor.inkSecondary
            metaViews.append(m)
        }
        if let sha = release.sha256 {
            let m = NSTextField(labelWithString: "SHA-256")
            m.font = .systemFont(ofSize: 11.5, weight: .medium)
            m.textColor = RXNativeColor.inkSecondary
            m.toolTip = "SHA-256: \(sha)"
            metaViews.append(m)
        }
        let metaRow = NSStackView(views: metaViews)
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 8

        let headCol = NSStackView(views: [topTitle, metaRow])
        headCol.orientation = .vertical
        headCol.alignment = .leading
        headCol.spacing = 6
        topTitle.widthAnchor.constraint(equalTo: headCol.widthAnchor).isActive = true

        let header = NSStackView(views: [appIcon, headCol])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14
        wrap.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: wrap.widthAnchor, constant: -48).isActive = true

        if !release.notes.isEmpty {
            let notesCard = makeNotesCard(release)
            wrap.addArrangedSubview(notesCard)
            notesCard.widthAnchor.constraint(equalTo: wrap.widthAnchor, constant: -48).isActive = true
        }
        if let statusView {
            wrap.addArrangedSubview(statusView)
            statusView.widthAnchor.constraint(equalTo: wrap.widthAnchor, constant: -48).isActive = true
        }

        contentStack.addArrangedSubview(wrap)
        wrap.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func makeNotesCard(_ release: UpdateCenter.ReleaseInfo) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.cornerCurve = .continuous
        card.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
        card.layer?.borderWidth = 0.75
        card.layer?.borderColor = RXNativeColor.hairline.cgColor

        let hdrLbl = NSTextField(labelWithString: String(localized: "Release Notes").uppercased())
        hdrLbl.font = .systemFont(ofSize: 10.5, weight: .semibold)
        hdrLbl.textColor = RXNativeColor.inkSecondary
        let linkBtn = makeLinkBtn(String(localized: "View on GitHub"), url: release.htmlURL)
        let hdr = NSStackView(views: [hdrLbl, NSView(), linkBtn])
        hdr.orientation = .horizontal
        hdr.alignment = .centerY
        hdr.translatesAutoresizingMaskIntoConstraints = false

        let hair = NSView()
        hair.wantsLayer = true
        hair.layer?.backgroundColor = RXNativeColor.hairline.cgColor
        hair.translatesAutoresizingMaskIntoConstraints = false

        let tv = NSTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 12, height: 12)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textStorage?.setAttributedString(renderReleaseNotesAttributed(release.notes))

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = tv
        scroll.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(hdr)
        card.addSubview(hair)
        card.addSubview(scroll)
        NSLayoutConstraint.activate([
            hdr.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            hdr.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            hdr.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            hair.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            hair.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            hair.topAnchor.constraint(equalTo: hdr.bottomAnchor, constant: 8),
            hair.heightAnchor.constraint(equalToConstant: 1),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: hair.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 220),
        ])
        return card
    }

    private func makeStatusCard(tint: NSColor, activeStep: Int, ready: Bool, inner: [NSView]) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = tint.withAlphaComponent(0.08).cgColor
        box.layer?.borderWidth = 0.75
        box.layer?.borderColor = tint.withAlphaComponent(0.28).cgColor

        let stepper = makeStepper(activeStep: activeStep, ready: ready)
        let hair = NSView()
        hair.wantsLayer = true
        hair.layer?.backgroundColor = RXNativeColor.hairline.withAlphaComponent(0.6).cgColor
        hair.translatesAutoresizingMaskIntoConstraints = false
        hair.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let stack = NSStackView(views: [stepper, hair] + inner)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            stepper.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hair.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        for v in inner {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return box
    }

    private func makeStepper(activeStep: Int, ready: Bool) -> NSView {
        let titles = [String(localized: "Download"), String(localized: "Verify & Extract"), String(localized: "Restart")]
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        for (idx, title) in titles.enumerated() {
            if idx > 0 {
                let line = NSView()
                line.wantsLayer = true
                line.layer?.cornerRadius = 0.75
                line.layer?.backgroundColor = (idx <= activeStep ? (ready ? RXNativeColor.success : RXNativeColor.accent).withAlphaComponent(0.45) : RXNativeColor.hairline).cgColor
                line.translatesAutoresizingMaskIntoConstraints = false
                line.heightAnchor.constraint(equalToConstant: 1.5).isActive = true
                line.setContentHuggingPriority(.defaultLow, for: .horizontal)
                row.addArrangedSubview(line)
            }
            let isDone = idx < activeStep
            let isCur = idx == activeStep
            let lbl = NSTextField(labelWithString: isDone ? "✓ \(title)" : (isCur ? "● \(title)" : "○ \(title)"))
            lbl.font = .systemFont(ofSize: 11, weight: isDone || isCur ? .semibold : .medium)
            lbl.textColor = isDone ? RXNativeColor.success : (isCur ? (ready ? RXNativeColor.success : RXNativeColor.ink) : RXNativeColor.inkTertiary)
            lbl.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(lbl)
        }
        return row
    }

    private func renderReleaseNotesAttributed(_ markdown: String) -> NSAttributedString {
        let blocks = ReleaseNotesParser.parse(markdown)
        let out = NSMutableAttributedString()
        for (idx, block) in blocks.enumerated() {
            if idx > 0 { out.append(NSAttributedString(string: "\n")) }
            switch block {
            case let .heading(level, text):
                out.append(NSAttributedString(string: text + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: level <= 2 ? 13.5 : 12.5, weight: .semibold),
                    .foregroundColor: RXNativeColor.ink,
                ]))
            case .divider:
                out.append(NSAttributedString(string: "────────────────\n", attributes: [.foregroundColor: RXNativeColor.hairline]))
            case let .bullet(indent, text):
                let pad = String(repeating: "  ", count: indent)
                out.append(NSAttributedString(string: "\(pad)• \(text)\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5),
                    .foregroundColor: RXNativeColor.inkSecondary,
                ]))
            case let .numbered(number, text):
                out.append(NSAttributedString(string: "\(number). \(text)\n", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular),
                    .foregroundColor: RXNativeColor.inkSecondary,
                ]))
            case let .codeBlock(code):
                out.append(NSAttributedString(string: code + "\n", attributes: [
                    .font: RXNativeFont.mono,
                    .foregroundColor: RXNativeColor.ink,
                    .backgroundColor: RXNativeColor.ink.withAlphaComponent(0.06),
                ]))
            case let .paragraph(text):
                out.append(NSAttributedString(string: text + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5),
                    .foregroundColor: RXNativeColor.inkSecondary,
                ]))
            }
        }
        return out
    }

    private func addFooterLabel(_ text: String, tertiary: Bool) {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = RXNativeFont.help
        lbl.textColor = tertiary ? RXNativeColor.inkTertiary : RXNativeColor.inkSecondary
        footerStack.addArrangedSubview(lbl)
    }

    private func makeBtn(_ title: String, primary: Bool = false, isDefault: Bool = false, action: Selector) -> NSButton {
        let b = RXNativeButton(title: title, style: primary ? .primary : .secondary, target: self, action: action)
        if isDefault { b.keyEquivalent = "\r" }
        return b
    }

    private func makePlainBtn(_ title: String, action: Selector) -> NSButton {
        RXNativeButton(title: title, style: .ghost, size: .small, target: self, action: action)
    }

    private func makeLinkBtn(_ title: String, url: URL) -> NSButton {
        let b = RXNativeButton(title: "\(title) ↗", style: .ghost, size: .small, target: self, action: #selector(onOpenLink(_:)))
        b.customTint = RXNativeColor.accent
        b.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
        return b
    }

    @objc private func onOpenLink(_ sender: NSButton) {
        if let raw = sender.identifier?.rawValue, let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func onCancelAndClose() { center.cancelActiveOperation(); onClose() }
    @objc private func onCancelOp() { center.cancelActiveOperation() }
    @objc private func onCloseTapped() { onClose() }
    @objc private func onCheckAgain() { center.checkNow(force: true) }
    @objc private func onSkip() {
        if case let .available(release) = center.state { center.skipVersion(release.version) }
    }
    @objc private func onDownloadInstall() {
        if case let .available(release) = center.state { center.downloadAndInstall(release) }
    }
    @objc private func onRelaunch() {
        if case let .readyToRelaunch(release, url) = center.state { center.installAndRelaunch(release, stagedAppURL: url) }
    }
}

private enum ReleaseNotesBlock: Sendable {
    case heading(level: Int, text: String)
    case divider
    case bullet(indent: Int, text: String)
    case numbered(number: String, text: String)
    case codeBlock(String)
    case paragraph(String)
}

private enum ReleaseNotesParser {
    static func parse(_ markdown: String) -> [ReleaseNotesBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [ReleaseNotesBlock] = []
        var paragraphBuffer: [String] = []
        var inCodeFence = false
        var codeBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            blocks.append(.paragraph(paragraphBuffer.joined(separator: " ")))
            paragraphBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                if inCodeFence {
                    blocks.append(.codeBlock(codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    inCodeFence = false
                } else {
                    inCodeFence = true
                }
                continue
            }

            if inCodeFence {
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if isHorizontalRule(trimmed) {
                flushParagraph()
                blocks.append(.divider)
                continue
            }

            if let (level, heading) = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: level, text: heading))
                continue
            }

            if let (indent, text) = parseBullet(line) {
                flushParagraph()
                blocks.append(.bullet(indent: indent, text: text))
                continue
            }

            if let (number, text) = parseNumbered(trimmed) {
                flushParagraph()
                blocks.append(.numbered(number: number, text: text))
                continue
            }

            paragraphBuffer.append(trimmed)
        }

        if inCodeFence, !codeBuffer.isEmpty {
            blocks.append(.codeBlock(codeBuffer.joined(separator: "\n")))
        }
        flushParagraph()
        return blocks
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1 ... 6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (hashes, title)
    }

    private static func parseBullet(_ line: String) -> (Int, String)? {
        let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" })
        let rest = line.dropFirst(leadingSpaces.count)
        guard rest.count >= 2,
              let first = rest.first,
              first == "-" || first == "*" || first == "+",
              rest.dropFirst().first == " "
        else { return nil }
        let text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
        let indent = leadingSpaces.contains("\t") ? 1 : (leadingSpaces.count / 2)
        return text.isEmpty ? nil : (min(indent, 2), text)
    }

    private static func parseNumbered(_ trimmed: String) -> (String, String)? {
        let digits = trimmed.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        let afterDigits = trimmed.dropFirst(digits.count)
        guard afterDigits.hasPrefix(". ") else { return nil }
        let text = afterDigits.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (String(digits), text)
    }
}

private final class UpdateAppearanceView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
