//
//  AssistantConfiguration.swift
//  AssistantKit
//
//  Host-configurable descriptors, prompts, storage namespaces, and extension
//  hooks that keep `AssistantKit` completely independent of any specific app.
//

import Foundation

// MARK: - Tool Group Descriptor

public nonisolated struct AssistantToolGroupDescriptor: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let systemImage: String
    public let isReadOnly: Bool

    public init(
        id: String,
        displayName: String,
        subtitle: String = "",
        systemImage: String = "wrench.and.screwdriver",
        isReadOnly: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.isReadOnly = isReadOnly
    }

    public static let skillsGroupID = "skills"
    public static let mcpGroupID = "mcp"

    public static var skillsDefault: AssistantToolGroupDescriptor {
        AssistantToolGroupDescriptor(
            id: skillsGroupID,
            displayName: String(localized: "Skills", bundle: .module),
            subtitle: String(localized: "Load built-in and custom assistant skills", bundle: .module),
            systemImage: "wand.and.stars",
            isReadOnly: true
        )
    }

    public static var mcpDefault: AssistantToolGroupDescriptor {
        AssistantToolGroupDescriptor(
            id: mcpGroupID,
            displayName: String(localized: "MCP Tools", bundle: .module),
            subtitle: String(localized: "Call tools exposed by configured MCP servers", bundle: .module),
            systemImage: "puzzlepiece.extension",
            isReadOnly: false
        )
    }
}

// MARK: - Skill Category Descriptor

public nonisolated struct AssistantSkillCategoryDescriptor: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let systemImage: String

    public init(id: String, displayName: String, systemImage: String = "wand.and.stars") {
        self.id = id
        self.displayName = displayName
        self.systemImage = systemImage
    }

    public static let general = AssistantSkillCategoryDescriptor(
        id: "general",
        displayName: String(localized: "General", bundle: .module),
        systemImage: "sparkles"
    )
}

// MARK: - Welcome Prompt Preset

public nonisolated struct AssistantPromptPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let prompt: String

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String,
        systemImage: String = "sparkles",
        prompt: String
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.prompt = prompt
    }

    public static var defaultPresets: [AssistantPromptPreset] {
        [
            AssistantPromptPreset(
                id: "summarize-notes",
                title: String(localized: "Summarize & Structure", bundle: .module),
                subtitle: String(localized: "Turn messy notes or logs into clear action items", bundle: .module),
                systemImage: "text.alignleft",
                prompt: String(localized: "Summarize the content I share into key takeaways, decisions, and clear next steps.", bundle: .module)
            ),
            AssistantPromptPreset(
                id: "analyze-problem",
                title: String(localized: "Debug & Troubleshoot", bundle: .module),
                subtitle: String(localized: "Explain error messages and suggest root causes", bundle: .module),
                systemImage: "stethoscope",
                prompt: String(localized: "Help me analyze an issue or error trace, identify likely root causes, and propose safe fixes.", bundle: .module)
            ),
            AssistantPromptPreset(
                id: "draft-plan",
                title: String(localized: "Draft a Plan", bundle: .module),
                subtitle: String(localized: "Break down a complex task step by step", bundle: .module),
                systemImage: "list.bullet.clipboard",
                prompt: String(localized: "Help me break down a task into concrete steps, tradeoffs, and verification checks.", bundle: .module)
            ),
            AssistantPromptPreset(
                id: "write-code",
                title: String(localized: "Write & Review Code", bundle: .module),
                subtitle: String(localized: "Generate clean snippets or review edge cases", bundle: .module),
                systemImage: "chevron.left.forwardslash.chevron.right",
                prompt: String(localized: "Review or write a clean solution with edge-case checks and clear explanations.", bundle: .module)
            ),
        ]
    }
}

// MARK: - Composer Send Behavior

public nonisolated enum AssistantComposerSendBehavior: String, Codable, CaseIterable, Hashable, Sendable {
    /// Return sends; Command / Shift / Option / Control + Return inserts a newline.
    case returnToSend
    /// Return inserts a newline; Command + Return sends (FlowDown `useConfirmationOnSend`).
    case commandReturnToSend

    public var localizedTitle: String {
        switch self {
        case .returnToSend:
            String(localized: "Return to Send", bundle: .module)
        case .commandReturnToSend:
            String(localized: "⌘ + Return to Send", bundle: .module)
        }
    }
}

// MARK: - Haptic Feedback Strength

public nonisolated enum AssistantHapticStrength: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case off
    case light
    case medium
    case strong

    public var id: String { rawValue }

    /// Active intensity levels shown in Settings when haptic feedback is enabled.
    public static let activeCases: [AssistantHapticStrength] = [.light, .medium, .strong]

    public var isEnabled: Bool { self != .off }

    public var localizedTitle: String {
        switch self {
        case .off:
            String(localized: "Off", bundle: .module)
        case .light:
            String(localized: "Light", bundle: .module)
        case .medium:
            String(localized: "Medium", bundle: .module)
        case .strong:
            String(localized: "Strong", bundle: .module)
        }
    }
}

// MARK: - Assistant Configuration

public nonisolated struct AssistantConfiguration: Sendable {
    public var appName: String
    public var assistantName: String
    public var storageNamespace: String
    public var keychainService: String
    public var diskDirectoryName: String
    public var diskDirectoryURL: URL?
    public var defaultClientName: String

    public var defaultContextTokenBudget: Int
    public var contextTokenBudgetPresets: [Int]
    public var maxRemoteToolRounds: Int

    public var askModeSystemPrompt: String
    public var agentModeSystemPrompt: String
    public var compressionSystemPrompt: String
    public var rollingCompactionSystemPrompt: String
    public var titleGenerationSystemPrompt: String
    public var memorySummarySystemPrompt: String

    public var supportsAskMode: Bool
    public var supportsAgentModeUpgrade: Bool
    public var toolGroups: [AssistantToolGroupDescriptor]
    public var builtInSkills: [AssistantSkill]
    public var skillCategories: [AssistantSkillCategoryDescriptor]
    public var rewriteActions: [AssistantRewriteAction]
    public var defaultWelcomePrompts: [AssistantPromptPreset]
    public var builtInTemplates: [AssistantChatTemplate]
    public var defaultComposerSendBehavior: AssistantComposerSendBehavior
    public var defaultHapticStrength: AssistantHapticStrength
    public var defaultLargeTextPasteThreshold: Int
    public var streamingRequestTimeout: TimeInterval
    /// Opt-in native speech dictation button in the composer (requires host Info.plist usage descriptions).
    public var enableVoiceInput: Bool

    /// Tool function names whose invocations should render as structured command/operation cards.
    public var operationToolNames: Set<String>
    /// Host-provided footnote shown in onboarding/setup views (e.g. Keychain privacy guarantee).
    public var privacyFootnote: String

    public init(
        appName: String = "Assistant",
        assistantName: String = "AI Assistant",
        storageNamespace: String? = nil,
        keychainService: String? = nil,
        diskDirectoryName: String = "AssistantKit",
        diskDirectoryURL: URL? = nil,
        defaultClientName: String? = nil,
        defaultContextTokenBudget: Int = 200_000,
        contextTokenBudgetPresets: [Int] = [64_000, 128_000, 200_000, 400_000, 1_000_000],
        maxRemoteToolRounds: Int = 64,
        askModeSystemPrompt: String? = nil,
        agentModeSystemPrompt: String? = nil,
        compressionSystemPrompt: String? = nil,
        rollingCompactionSystemPrompt: String? = nil,
        titleGenerationSystemPrompt: String? = nil,
        memorySummarySystemPrompt: String? = nil,
        supportsAskMode: Bool = true,
        supportsAgentModeUpgrade: Bool = true,
        toolGroups: [AssistantToolGroupDescriptor] = [.skillsDefault],
        builtInSkills: [AssistantSkill] = [],
        skillCategories: [AssistantSkillCategoryDescriptor] = [.general],
        rewriteActions: [AssistantRewriteAction] = AssistantRewriteAction.defaultPresets,
        defaultWelcomePrompts: [AssistantPromptPreset] = AssistantPromptPreset.defaultPresets,
        builtInTemplates: [AssistantChatTemplate] = AssistantChatTemplate.defaultTemplates,
        defaultComposerSendBehavior: AssistantComposerSendBehavior = .returnToSend,
        defaultHapticStrength: AssistantHapticStrength = .medium,
        defaultLargeTextPasteThreshold: Int = 1_000,
        streamingRequestTimeout: TimeInterval = 900,
        enableVoiceInput: Bool = false,
        operationToolNames: Set<String> = [],
        privacyFootnote: String? = nil
    ) {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.assistantkit.app"
        let ns = storageNamespace ?? "\(bundleID).assistant"
        self.appName = appName
        self.assistantName = assistantName
        self.storageNamespace = ns
        self.keychainService = keychainService ?? "\(ns).apikeys"
        self.diskDirectoryName = diskDirectoryName
        self.diskDirectoryURL = diskDirectoryURL
        self.defaultClientName = defaultClientName ?? assistantName
        self.defaultContextTokenBudget = defaultContextTokenBudget
        self.contextTokenBudgetPresets = contextTokenBudgetPresets
        self.maxRemoteToolRounds = max(1, maxRemoteToolRounds)

        self.askModeSystemPrompt = askModeSystemPrompt ?? """
        You are \(assistantName) in read-only Ask mode inside \(appName).

        Rules:
        1. Reply in the same language the user writes in.
        2. Answer directly from the user's question and any attached context without executing external actions or mutations.
        3. If answering accurately requires running a tool or querying live state, call `request_agent_mode` with a concise reason so the user can approve switching to Agent mode.
        4. Keep answers crisp, structured, and scannable.
        """

        self.agentModeSystemPrompt = agentModeSystemPrompt ?? """
        You are \(assistantName), the built-in AI assistant inside \(appName).

        Rules:
        1. Reply in the same language the user writes in.
        2. Use available tools to gather real facts before answering about live workspace state. Never fabricate tool outputs or unobserved data.
        3. Every tool accepts a required `reason` field: write a crisp, natural phrase in the user's language explaining why you are making that call.
        4. If a tool requires user approval and the user declines it, acknowledge calmly and do not retry the declined action without being asked.
        5. Keep answers crisp and scannable, leading with the key conclusion.
        """

        self.compressionSystemPrompt = compressionSystemPrompt ?? """
        You are an expert technical summarization assistant.
        Compress the previous conversation into a crisp, structured Markdown brief:
        1. Preserve every key entity, confirmed finding, decision, and tool outcome.
        2. List completed actions and open follow-up items clearly as bullet points.
        3. Drop redundant raw chatter while keeping exact file paths, identifiers, error codes, and config values.
        4. Reply in the same language as the original conversation. Do not wrap the whole reply in a markdown code fence.
        """

        self.rollingCompactionSystemPrompt = rollingCompactionSystemPrompt ?? """
        You are maintaining a rolling memory summary for an ongoing assistant session.
        Merge the existing summary (if any) and new turns into one crisp, factual Markdown brief:
        - Preserve exact identifiers, file paths, decisions, error codes, and config values.
        - List verified findings, tool outcomes, and pending next steps.
        - Drop repetitive logs and pleasantries. Match the conversation language.
        """

        self.titleGenerationSystemPrompt = titleGenerationSystemPrompt ?? """
        Generate a very short title (3-12 words or 4-14 Chinese characters) and one relevant emoji for this conversation.
        Match the user's language. Reply in exactly two lines with no quotes or markdown:
        EMOJI: <single emoji>
        TITLE: <short title>
        """

        self.memorySummarySystemPrompt = memorySummarySystemPrompt ?? """
        Summarize this conversation in 2-4 crisp bullet points (preserve key entities, findings, decisions, and pending items). Plain text only.
        """

        self.supportsAskMode = supportsAskMode
        self.supportsAgentModeUpgrade = supportsAgentModeUpgrade
        self.toolGroups = toolGroups
        self.builtInSkills = builtInSkills
        self.skillCategories = skillCategories
        self.rewriteActions = rewriteActions
        self.defaultWelcomePrompts = defaultWelcomePrompts
        self.builtInTemplates = builtInTemplates
        self.defaultComposerSendBehavior = defaultComposerSendBehavior
        self.defaultHapticStrength = defaultHapticStrength
        self.defaultLargeTextPasteThreshold = max(128, defaultLargeTextPasteThreshold)
        self.streamingRequestTimeout = max(30, streamingRequestTimeout)
        self.enableVoiceInput = enableVoiceInput
        self.operationToolNames = operationToolNames
        self.privacyFootnote = privacyFootnote ?? String(
            localized: "API keys are stored securely in your device Keychain.",
            bundle: .module
        )
    }

    public static let `default` = AssistantConfiguration()
}
