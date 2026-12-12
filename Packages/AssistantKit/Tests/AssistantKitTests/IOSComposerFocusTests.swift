#if os(iOS)
import AssistantKit
@testable import AssistantUI
import SwiftUI
import UIKit
import XCTest

@MainActor
final class IOSComposerFocusTests: XCTestCase {
    private func makeManager() throws -> AssistantManager {
        let suite = "com.assistantkit.tests.ios-focus.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AssistantKit-IOSComposerFocusTests-\(UUID().uuidString)", isDirectory: true)
        let manager = AssistantManager(
            configuration: AssistantConfiguration(
                appName: "TestApp",
                assistantName: "Test AI",
                storageNamespace: suite,
                diskDirectoryName: "TestAssistant",
                diskDirectoryURL: tempDir
            ),
            defaults: defaults
        )
        let provider = AIProviderConfig(
            name: "Test Mock",
            kind: .openAICompatible,
            baseURL: "http://127.0.0.1:1/v1",
            model: "test-model",
            isEnabled: true
        )
        try manager.providerStore.addProvider(provider, apiKey: "sk-test", makeActive: true)
        return manager
    }

    private func findFirst<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T {
            return match
        }
        for subview in view.subviews {
            if let found = findFirst(type, in: subview) {
                return found
            }
        }
        return nil
    }

    private func pumpRunLoop(seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testTabAccessoryActivationFocusesTextViewAndHitTestsCleanly() throws {
        let manager = try makeManager()
        XCTAssertTrue(manager.isReadyToChat)

        let rootView = TabView {
            AssistantIOSView(assistant: manager)
                .tabItem { Label("Chat", systemImage: "sparkles") }
        }
        .assistantBottomAccessory(assistant: manager)

        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let window: UIWindow
        if let windowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        let hosting = UIHostingController(rootView: rootView)
        window.rootViewController = hosting
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        pumpRunLoop(seconds: 0.4)

        // Simulate tapping the iOS 26.1+ floating TabView bottom accessory.
        manager.isComposerActive = true
        pumpRunLoop(seconds: 0.8)

        let textView = findFirst(IOSComposerUITextView.self, in: window)
        XCTAssertNotNil(textView, "Expanded UnifiedComposerView should mount IOSComposerUITextView")
        guard let textView else { return }

        XCTAssertNotNil(textView.window, "IOSComposerUITextView must be attached to the key window")
        XCTAssertTrue(
            textView.isFirstResponder,
            "IOSComposerUITextView must become UIKit first responder when composer activates (canBecomeFirstResponder=\(textView.canBecomeFirstResponder), frame=\(textView.frame))"
        )

        // Verify nothing (glass effect, border overlay, safeAreaInset container) intercepts taps on the editor.
        let centerInWindow = textView.convert(
            CGPoint(x: textView.bounds.midX, y: textView.bounds.midY),
            to: window
        )
        let hitView = window.hitTest(centerInWindow, with: nil)
        XCTAssertNotNil(hitView)
        XCTAssertTrue(
            hitView === textView || (hitView?.isDescendant(of: textView) ?? false),
            "Hit test at editor center should land inside IOSComposerUITextView, got: \(String(describing: hitView))"
        )

        // Dismissing keyboard should cleanly resign first responder and collapse the expanded composer.
        textView.cancelPendingFocusAndResign()
        pumpRunLoop(seconds: 0.3)
        XCTAssertFalse(textView.isFirstResponder)
        XCTAssertFalse(manager.isComposerActive)
    }
}
#endif
